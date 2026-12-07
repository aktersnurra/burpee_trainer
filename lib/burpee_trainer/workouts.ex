defmodule BurpeeTrainer.Workouts do
  @moduledoc """
  Context for workout source plans and workout sessions.
  All queries are scoped by `user_id`.
  """

  import Ecto.Query
  require Logger

  alias Ecto.Multi
  alias BurpeeTrainer.Accounts.{Scope, User}

  alias BurpeeTrainer.{PlanCompiler, UserTime}

  alias BurpeeTrainer.PlanCompiler.{ProgramHash, WorkoutDefinition}

  alias BurpeeTrainer.Goals
  alias BurpeeTrainer.Goals.Goal
  alias BurpeeTrainer.Levels
  alias BurpeeTrainer.Milestones
  alias BurpeeTrainer.Repo
  alias BurpeeTrainer.Scoring
  alias BurpeeTrainer.Workouts.Fatigue

  alias BurpeeTrainer.Workouts.{
    Error,
    PoseCaptureRun,
    PoseTraceChunk,
    WorkoutPlan,
    WorkoutSession,
    WorkoutVideo
  }

  # A session is eligible to set a pace PR only when it is a genuine effort:
  # a full-length-ish bout (≤ 20 min) of at least this many burpees.
  @pace_pr_min_count 20
  @pace_pr_max_duration 1200
  # ---------------------------------------------------------------------------
  # Plans
  # ---------------------------------------------------------------------------

  @doc "Lists the user's published plans together with shared published built-ins."
  @spec list_library(Scope.t()) :: [WorkoutPlan.t()]
  def list_library(%Scope{user: %User{id: user_id}}) do
    Repo.all(
      from(plan in WorkoutPlan,
        where:
          plan.state == :published and
            (plan.user_id == ^user_id or (is_nil(plan.user_id) and plan.origin == :built_in)),
        order_by: [asc: plan.name, asc: plan.id]
      )
    )
  end

  @spec get_library_plan(Scope.t(), pos_integer()) ::
          {:ok, WorkoutPlan.t()} | {:error, Error.t()}
  def get_library_plan(%Scope{user: %User{id: user_id}}, plan_id)
      when is_integer(plan_id) and plan_id > 0 do
    case Repo.get(WorkoutPlan, plan_id) do
      %WorkoutPlan{state: :published, user_id: ^user_id} = plan ->
        {:ok, plan}

      %WorkoutPlan{state: :published, user_id: nil, origin: :built_in} = plan ->
        {:ok, plan}

      %WorkoutPlan{state: :archived, user_id: ^user_id} ->
        {:error, Error.new(:archived_workout, %{plan_id: plan_id})}

      %WorkoutPlan{user_id: ^user_id} ->
        {:error, Error.new(:published_required, %{plan_id: plan_id})}

      _unavailable ->
        {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}
    end
  end

  def get_library_plan(%Scope{}, plan_id),
    do: {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}

  @spec get_draft(Scope.t(), pos_integer()) ::
          {:ok, WorkoutPlan.t()} | {:error, Error.t()}
  def get_draft(%Scope{user: %User{id: user_id}}, draft_id)
      when is_integer(draft_id) and draft_id > 0 do
    case Repo.get(WorkoutPlan, draft_id) do
      %WorkoutPlan{user_id: ^user_id, state: :draft} = draft ->
        {:ok, draft}

      %WorkoutPlan{user_id: ^user_id} ->
        {:error, Error.new(:draft_required, %{draft_id: draft_id})}

      %WorkoutPlan{} ->
        {:error, Error.new(:draft_not_owned, %{draft_id: draft_id})}

      nil ->
        {:error, Error.new(:draft_not_found, %{draft_id: draft_id})}
    end
  end

  def get_draft(%Scope{}, draft_id),
    do: {:error, Error.new(:draft_not_found, %{draft_id: draft_id})}

  @spec archive_plan(Scope.t(), pos_integer()) ::
          {:ok, WorkoutPlan.t()} | {:error, Error.t()}
  def archive_plan(%Scope{user: %User{} = user}, plan_id)
      when is_integer(plan_id) and plan_id > 0 do
    immediate_lifecycle_transaction(fn -> archive_owned_plan(user, plan_id) end)
  end

  def archive_plan(%Scope{}, plan_id),
    do: {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}

  defp canonical_draft_content(attrs) do
    with {:ok, definition_attrs} <- draft_definition(attrs),
         {:ok, definition} <- WorkoutDefinition.new(definition_attrs),
         {:ok, program} <- PlanCompiler.compile(definition) do
      {:ok,
       %{
         name: definition.name,
         request_text: attrs.request_text,
         definition_json: WorkoutDefinition.canonical_map(definition),
         program_json: ProgramHash.canonical_map(program),
         content_hash: ProgramHash.hash(program),
         burpee_type: definition.burpee_type,
         target_reps: definition.target_reps,
         target_duration_sec: definition.target_duration_sec
       }}
    end
  end

  defp draft_definition(%{definition: definition}) when is_map(definition),
    do: {:ok, definition}

  defp draft_definition(_attrs),
    do: {:error, Error.new(:invalid_workout_definition, %{field: :definition})}

  defp normalize_plan_write({:ok, %WorkoutPlan{} = plan}), do: {:ok, plan}

  defp normalize_plan_write({:error, %Ecto.Changeset{} = changeset}) do
    {:error,
     Error.new(:infeasible_workout_definition, %{
       errors: Enum.map(changeset.errors, fn {field, {message, _opts}} -> {field, message} end)
     })}
  end

  defp get_mutable_draft(%User{} = user, draft_id) do
    case get_draft(Scope.for_user(user), draft_id) do
      {:error, %Error{code: :draft_required}} ->
        {:error, Error.new(:workout_immutable, %{draft_id: draft_id})}

      result ->
        result
    end
  end

  defp publish_draft(%User{} = user, draft_id) do
    with {:ok, draft} <- get_mutable_draft(user, draft_id),
         :ok <- verify_stored_draft(draft) do
      draft
      |> WorkoutPlan.publish_changeset(lifecycle_now())
      |> Repo.update()
      |> normalize_plan_write()
    end
  end

  defp verify_stored_draft(%WorkoutPlan{} = draft) do
    with {:ok, expected} <-
           canonical_draft_content(%{
             definition: draft.definition_json,
             request_text: draft.request_text
           }) do
      exact? =
        draft.name == expected.name and draft.definition_json == expected.definition_json and
          draft.program_json == expected.program_json and
          draft.content_hash == expected.content_hash and
          draft.burpee_type == expected.burpee_type and
          draft.target_reps == expected.target_reps and
          draft.target_duration_sec == expected.target_duration_sec

      if exact? do
        :ok
      else
        {:error,
         Error.new(:infeasible_workout_definition, %{
           draft_id: draft.id,
           reason: :stored_program_mismatch
         })}
      end
    end
  end

  defp archive_owned_plan(%User{id: user_id}, plan_id) do
    with {:ok, plan} <- published_plan_for_archive(user_id, plan_id) do
      plan
      |> WorkoutPlan.archive_changeset(lifecycle_now())
      |> Repo.update()
      |> normalize_plan_write()
    end
  end

  defp published_plan_for_archive(user_id, plan_id) do
    case Repo.get(WorkoutPlan, plan_id) do
      %WorkoutPlan{user_id: ^user_id, state: :published} = plan ->
        {:ok, plan}

      %WorkoutPlan{user_id: ^user_id, state: :archived} ->
        {:error, Error.new(:archived_workout, %{plan_id: plan_id})}

      %WorkoutPlan{user_id: ^user_id} ->
        {:error, Error.new(:published_required, %{plan_id: plan_id})}

      _unavailable ->
        {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}
    end
  end

  defp immediate_lifecycle_transaction(fun) when is_function(fun, 0) do
    case Repo.immediate_transaction(fn ->
           case fun.() do
             {:ok, value} -> value
             {:error, %Error{} = error} -> Repo.rollback(error)
           end
         end) do
      {:ok, value} -> {:ok, value}
      {:error, %Error{} = error} -> {:error, error}
    end
  end

  defp lifecycle_now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp field_value(map, key) when is_map(map) do
    case Map.fetch(map, key) do
      {:ok, value} -> value
      :error -> Map.get(map, Atom.to_string(key))
    end
  end

  # ---------------------------------------------------------------------------
  # Pose capture
  # ---------------------------------------------------------------------------

  @doc """
  Ingest a deferred pose-trace batch for an already-saved, user-scoped session.

  Chunk indexes are idempotent per run. The run is completed only when the
  caller marks the final acknowledged batch complete.
  """
  @spec ingest_pose_trace_batch(
          Scope.t(),
          pos_integer(),
          Ecto.UUID.t(),
          [map()],
          boolean()
        ) ::
          {:ok, %{accepted_indexes: [non_neg_integer()], complete: boolean()}}
          | {:error, Ecto.Changeset.t() | :invalid_batch | :not_found | :gone}
  @spec ingest_pose_trace_batch(
          Scope.t(),
          pos_integer() | nil,
          Ecto.UUID.t(),
          [map()],
          boolean(),
          non_neg_integer() | nil
        ) ::
          {:ok, %{accepted_indexes: [non_neg_integer()], complete: boolean()}}
          | {:error, Ecto.Changeset.t() | :invalid_batch | :not_found | :gone}
  def ingest_pose_trace_batch(
        scope,
        session_id,
        client_session_id,
        chunks,
        complete?,
        expected_count \\ nil
      )

  def ingest_pose_trace_batch(
        %Scope{user: %User{id: user_id}},
        session_id,
        client_session_id,
        chunks,
        complete?,
        expected_count
      )
      when (is_nil(session_id) or (is_integer(session_id) and session_id > 0)) and
             is_binary(client_session_id) and is_list(chunks) and is_boolean(complete?) do
    # Devices whose storage predates server session IDs know only the client ID, which
    # is unique per user.
    identity = if(session_id, do: [id: session_id], else: [client_session_id: client_session_id])

    # A workout uploads as soon as it ends, before it is saved; only a saved one completes.
    Multi.new()
    |> Multi.run(:session, fn repo, _changes ->
      case repo.get_by(
             WorkoutSession,
             [user_id: user_id, client_session_id: client_session_id] ++ identity
           ) do
        %WorkoutSession{} = session ->
          {:ok, session}

        # No one's session: deleted or discarded, so the device's trace has no home.
        nil ->
          if repo.exists?(where(WorkoutSession, ^identity)),
            do: {:error, :not_found},
            else: {:error, :gone}
      end
    end)
    |> Multi.run(:run, fn repo, %{session: session} ->
      get_or_insert_deferred_pose_run(repo, user_id, session)
    end)
    |> Multi.run(:chunks, fn repo, %{run: run} ->
      insert_deferred_pose_chunks(repo, run, chunks)
    end)
    |> Multi.run(:completion, fn repo, %{run: run, session: session} ->
      complete? = complete? and session.state == :completed

      with :ok <- verify_pose_chunk_coverage(repo, run, complete?) do
        complete_deferred_pose_run(repo, run, session, complete?)
      end
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{chunks: accepted_indexes, completion: run, session: %{state: :started}}} ->
        {:ok,
         %{
           accepted_indexes: accepted_indexes,
           complete: run.status == :completed,
           awaiting_completion: true
         }}

      {:ok, %{chunks: accepted_indexes, completion: run}} ->
        {:ok, %{accepted_indexes: accepted_indexes, complete: run.status == :completed}}

      {:error, step, reason, _changes} ->
        # The device keeps a rejected trace; the log is the only place that says why.
        Logger.warning(
          "pose_trace_batch_rejected session_id=#{session_id} step=#{step} chunks=#{length(chunks)} " <>
            "first_index=#{inspect(chunks |> List.first() |> chunk_index())} complete=#{complete?} " <>
            "expected_count=#{inspect(expected_count)} reason=#{rejection_reason(reason)}"
        )

        {:error, reason}
    end
  end

  def ingest_pose_trace_batch(
        %Scope{},
        session_id,
        client_session_id,
        chunks,
        complete?,
        _expected_count
      ) do
    Logger.warning(
      "pose_trace_batch_rejected step=shape session_id=#{inspect(session_id)} " <>
        "client_session_id=#{inspect(client_session_id)} chunks_list=#{is_list(chunks)} complete=#{inspect(complete?)}"
    )

    {:error, :invalid_batch}
  end

  defp chunk_index(%{} = chunk), do: chunk_value(chunk, "chunk_index")
  defp chunk_index(_chunk), do: nil

  defp rejection_reason(%Ecto.Changeset{} = changeset) do
    errors = Ecto.Changeset.traverse_errors(changeset, fn {message, _opts} -> message end)

    "#{inspect(changeset.data.__struct__)} index=#{inspect(changeset.changes[:chunk_index])} errors=#{inspect(errors)}"
  end

  defp rejection_reason(reason), do: inspect(reason)

  defp get_or_insert_deferred_pose_run(repo, user_id, session) do
    case repo.get_by(PoseCaptureRun,
           workout_session_id: session.id,
           user_id: user_id
         ) do
      %PoseCaptureRun{} = run ->
        {:ok, run}

      nil ->
        changeset =
          %PoseCaptureRun{
            user_id: user_id,
            workout_session_id: session.id,
            status: :active
          }
          |> PoseCaptureRun.start_changeset(%{"started_at" => DateTime.utc_now(:second)})

        case repo.insert(changeset) do
          {:ok, run} ->
            {:ok, run}

          {:error, changeset} ->
            case repo.get_by(PoseCaptureRun,
                   workout_session_id: session.id,
                   user_id: user_id
                 ) do
              %PoseCaptureRun{} = run -> {:ok, run}
              nil -> {:error, changeset}
            end
        end
    end
  end

  # Every chunk the device sends is settled, so a trace can always finish uploading:
  # stored, already stored (the first copy of an index wins), or unstorable. The
  # device can never repair or re-send a chunk; an unstorable one is logged and
  # acknowledged instead of rejecting the batch around it.
  defp insert_deferred_pose_chunks(repo, run, chunks) do
    chunks
    |> Enum.reduce_while({:ok, []}, fn attrs, {:ok, indexes} ->
      changeset = deferred_pose_chunk_changeset(run, attrs)
      index = Ecto.Changeset.get_field(changeset, :chunk_index)

      if changeset.valid? do
        case repo.insert(changeset,
               on_conflict: :nothing,
               conflict_target: [:pose_capture_run_id, :chunk_index]
             ) do
          {:ok, _chunk} -> {:cont, {:ok, [index | indexes]}}
          {:error, changeset} -> {:halt, {:error, changeset}}
        end
      else
        Logger.warning(
          "pose_trace_chunk_dropped run_id=#{run.id} reason=#{rejection_reason(changeset)}"
        )

        {:cont, {:ok, if(is_integer(index), do: [index | indexes], else: indexes)}}
      end
    end)
    |> case do
      {:ok, indexes} -> {:ok, indexes |> Enum.uniq() |> Enum.sort()}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp deferred_pose_chunk_changeset(run, attrs) when is_map(attrs) do
    payload = chunk_value(attrs, "payload")

    normalized = %{
      "segment" => chunk_value(attrs, "segment"),
      "chunk_index" => chunk_value(attrs, "chunk_index"),
      "started_at_ms" => chunk_value(attrs, "started_at_ms"),
      "ended_at_ms" => chunk_value(attrs, "ended_at_ms"),
      "sample_count" => chunk_value(attrs, "sample_count"),
      "payload_json" => Jason.encode!(payload)
    }

    %PoseTraceChunk{pose_capture_run_id: run.id}
    |> PoseTraceChunk.changeset(normalized)
  end

  defp deferred_pose_chunk_changeset(run, _attrs) do
    %PoseTraceChunk{pose_capture_run_id: run.id}
    |> PoseTraceChunk.changeset(%{})
  end

  defp chunk_value(attrs, key) do
    Map.get(attrs, key) || Map.get(attrs, String.to_existing_atom(key))
  end

  defp verify_pose_chunk_coverage(_repo, _run, false), do: :ok

  # The final batch completes whatever the device kept. Gaps, a missing tail, or
  # chunks written after the workout finished can never be re-sent; refusing them
  # would strand the whole trace.
  defp verify_pose_chunk_coverage(repo, run, true) do
    if repo.exists?(from(chunk in PoseTraceChunk, where: chunk.pose_capture_run_id == ^run.id)),
      do: :ok,
      else: {:error, :invalid_batch}
  end

  defp complete_deferred_pose_run(
         _repo,
         %PoseCaptureRun{status: :completed} = run,
         _session,
         _complete?
       ),
       do: {:ok, run}

  defp complete_deferred_pose_run(_repo, run, _session, false), do: {:ok, run}

  defp complete_deferred_pose_run(repo, run, session, true) do
    run
    |> PoseCaptureRun.complete_changeset(%{
      "workout_session_id" => session.id,
      "completed_at" => DateTime.utc_now(:second)
    })
    |> repo.update()
  end

  @spec start_plan(Scope.t(), pos_integer(), Ecto.UUID.t()) ::
          {:ok, WorkoutSession.t()} | {:error, Error.t()}
  def start_plan(%Scope{user: %User{id: user_id}}, plan_id, client_session_id)
      when is_integer(plan_id) and plan_id > 0 and is_binary(client_session_id) do
    start_session(user_id, client_session_id, fn ->
      with {:ok, plan} <- get_visible_plan_for_start(user_id, plan_id),
           :ok <- startable_plan(plan) do
        {:ok,
         %WorkoutSession{
           user_id: user_id,
           state: :started,
           source_kind: :plan,
           plan_id: plan.id,
           display_name_snapshot: plan.name,
           workout_type_snapshot: plan.burpee_type,
           burpee_type: plan.burpee_type,
           burpee_count_planned: plan.target_reps,
           duration_sec_planned: plan.target_duration_sec,
           program_snapshot: plan.program_json,
           content_hash: plan.content_hash,
           client_session_id: client_session_id,
           started_at: session_now()
         }}
      end
    end)
  end

  def start_plan(%Scope{}, plan_id, _client_session_id),
    do: {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}

  @spec start_video(Scope.t(), pos_integer(), Ecto.UUID.t()) ::
          {:ok, WorkoutSession.t()} | {:error, Error.t()}
  def start_video(%Scope{user: %User{id: user_id}}, video_id, client_session_id)
      when is_integer(video_id) and video_id > 0 and is_binary(client_session_id) do
    start_session(user_id, client_session_id, fn ->
      with {:ok, video} <- get_available_video_for_start(video_id),
           {:ok, snapshot, content_hash} <- canonical_video_snapshot(video) do
        {:ok,
         %WorkoutSession{
           user_id: user_id,
           state: :started,
           source_kind: :video,
           workout_video_id: video.id,
           display_name_snapshot: video.name,
           workout_type_snapshot: video.burpee_type,
           burpee_type: video.burpee_type,
           burpee_count_planned: video.burpee_count,
           duration_sec_planned: video.duration_sec,
           video_snapshot: snapshot,
           content_hash: content_hash,
           client_session_id: client_session_id,
           started_at: session_now()
         }}
      else
        {:error, %Error{code: :invalid_video_snapshot}} ->
          {:error, Error.new(:source_unavailable, %{video_id: video_id})}

        {:error, %Error{} = error} ->
          {:error, error}
      end
    end)
  end

  def start_video(%Scope{}, video_id, _client_session_id),
    do: {:error, Error.new(:source_unavailable, %{video_id: video_id})}

  defp canonical_video_snapshot(video) do
    ProgramHash.video_snapshot(%{
      "name" => video.name,
      "filename" => video.filename,
      "type" => Atom.to_string(video.burpee_type),
      "duration" => video.duration_sec,
      "count" => video.burpee_count,
      "format" => Atom.to_string(video.format)
    })
  end

  defp valid_start_token(token) do
    case Ecto.UUID.cast(token) do
      {:ok, ^token} -> :ok
      _ -> {:error, Error.new(:invalid_start_token)}
    end
  end

  defp existing_start(user_id, token, kind, id, hash) do
    case Repo.get_by(WorkoutSession, user_id: user_id, client_session_id: token) do
      nil ->
        :new

      session ->
        source_id =
          if session.source_kind == :plan,
            do: session.plan_id,
            else: session.workout_video_id

        if session.source_kind == kind and source_id == id and session.content_hash == hash,
          do: {:existing, session},
          else: {:error, Error.new(:start_token_source_mismatch)}
    end
  end

  defp start_session(user_id, client_session_id, source) when is_function(source, 0) do
    Repo.immediate_transaction(fn ->
      with :ok <- valid_start_token(client_session_id),
           {:ok, proposed} <- source.() do
        id =
          if proposed.source_kind == :plan,
            do: proposed.plan_id,
            else: proposed.workout_video_id

        case existing_start(
               user_id,
               client_session_id,
               proposed.source_kind,
               id,
               proposed.content_hash
             ) do
          {:existing, session} ->
            session

          :new ->
            case proposed |> WorkoutSession.start_changeset() |> Repo.insert() do
              {:ok, inserted} -> inserted
              {:error, changeset} -> Repo.rollback(changeset)
            end

          {:error, error} ->
            Repo.rollback(error)
        end
      else
        {:error, error} -> Repo.rollback(error)
      end
    end)
    |> case do
      {:ok, %WorkoutSession{} = session} ->
        {:ok, session}

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, Error.new(:source_unavailable, %{errors: changeset.errors})}
    end
  end

  defp get_visible_plan_for_start(user_id, plan_id) do
    case Repo.one(
           from(plan in WorkoutPlan,
             where:
               plan.id == ^plan_id and
                 (plan.user_id == ^user_id or
                    (is_nil(plan.user_id) and plan.origin == :built_in))
           )
         ) do
      %WorkoutPlan{} = plan -> {:ok, plan}
      nil -> {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}
    end
  end

  defp startable_plan(%WorkoutPlan{state: :published}), do: :ok

  defp startable_plan(%WorkoutPlan{state: :draft, id: id}),
    do: {:error, Error.new(:draft_cannot_start, %{plan_id: id})}

  defp startable_plan(%WorkoutPlan{state: :archived, id: id}),
    do: {:error, Error.new(:archived_workout, %{plan_id: id})}

  defp get_available_video_for_start(video_id) do
    case Repo.get(WorkoutVideo, video_id) do
      %WorkoutVideo{available: true, format: :follow_along} = video -> {:ok, video}
      _missing_or_unavailable -> {:error, Error.new(:source_unavailable, %{video_id: video_id})}
    end
  end

  @spec current_started_session(Scope.t()) :: WorkoutSession.t() | nil
  def current_started_session(%Scope{user: %User{id: user_id}}) do
    Repo.one(
      from(session in WorkoutSession,
        where: session.user_id == ^user_id and session.state == :started,
        order_by: [desc: session.started_at, desc: session.id],
        limit: 1
      )
    )
  end

  @spec resume_session(Scope.t(), pos_integer()) ::
          {:ok, WorkoutSession.t()} | {:error, Error.t()}
  def resume_session(%Scope{user: %User{id: user_id}}, session_id)
      when is_integer(session_id) and session_id > 0 do
    case Repo.get_by(WorkoutSession, id: session_id, user_id: user_id) do
      %WorkoutSession{state: :started} = session ->
        {:ok, session}

      %WorkoutSession{state: :completed} ->
        {:error, Error.new(:session_already_completed, %{session_id: session_id})}

      nil ->
        {:error, Error.new(:session_not_owned, %{session_id: session_id})}
    end
  end

  def resume_session(%Scope{}, session_id),
    do: {:error, Error.new(:session_not_owned, %{session_id: session_id})}

  @spec complete_session(Scope.t(), pos_integer(), map(), term()) ::
          {:ok, WorkoutSession.t()} | {:error, Error.t() | Ecto.Changeset.t()}
  def complete_session(
        %Scope{user: %User{id: user_id} = user},
        session_id,
        attrs,
        capture
      )
      when is_integer(session_id) and session_id > 0 and is_map(attrs) do
    Repo.immediate_transaction(fn ->
      case Repo.get_by(WorkoutSession, id: session_id, user_id: user_id) do
        %WorkoutSession{state: :completed} ->
          Repo.rollback(Error.new(:session_already_completed, %{session_id: session_id}))

        %WorkoutSession{state: :started} = session ->
          changeset =
            session
            |> WorkoutSession.completion_changeset(attrs, session_now())
            |> apply_session_capture(capture)
            |> maybe_with_snapshot_deviation(session)
            |> with_derived_session_fields(user_id, user.timezone)

          completed = persist_completed_session(user, changeset, &Repo.update/1)
          complete_uploaded_pose_run(completed)
          BurpeeTrainer.Queue.complete_for_session(completed.id)
          completed

        nil ->
          Repo.rollback(Error.new(:session_not_owned, %{session_id: session_id}))
      end
    end)
    |> case do
      {:ok, %WorkoutSession{} = session} ->
        {:ok, session}

      {:error, %Error{} = error} ->
        {:error, error}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:error, changeset}
    end
  end

  def complete_session(%Scope{}, session_id, _attrs, _capture),
    do: {:error, Error.new(:session_not_owned, %{session_id: session_id})}

  # Poses upload from the finish screen, before Save; saving completes what arrived.
  defp complete_uploaded_pose_run(%WorkoutSession{id: session_id}) do
    with %PoseCaptureRun{status: :active} = run <-
           Repo.get_by(PoseCaptureRun, workout_session_id: session_id),
         true <- Repo.exists?(where(PoseTraceChunk, pose_capture_run_id: ^run.id)) do
      run
      |> PoseCaptureRun.complete_changeset(%{"completed_at" => DateTime.utc_now(:second)})
      |> Repo.update!()
    end
  end

  @doc """
  Logs a session done away from the phone (`source_kind: :manual`). Like a completion it
  gets its derived fields, may reach the active goal, and queues the coach's summary and
  the next plan; not the memory or a session insight, which the one logging it (Claude)
  keeps itself.
  """
  @spec log_session(Scope.t(), map(), DateTime.t()) ::
          {:ok, WorkoutSession.t()} | {:error, Ecto.Changeset.t() | Error.t()}
  def log_session(
        %Scope{user: %User{id: user_id} = user},
        attrs,
        %DateTime{} = completed_at
      )
      when is_map(attrs) do
    Repo.immediate_transaction(fn ->
      changeset =
        user_id
        |> WorkoutSession.manual_changeset(attrs, completed_at)
        |> with_derived_session_fields(user_id, user.timezone)

      persist_completed_session(user, changeset, &Repo.insert/1)
    end)
  end

  @doc """
  Corrects the athlete's feedback on a completed session (notes, tags, mood, limiter,
  preference, energy and heat); nothing else of a completed session changes.
  """
  @spec correct_session_feedback(Scope.t(), pos_integer(), map()) ::
          {:ok, WorkoutSession.t()} | {:error, :not_found | Ecto.Changeset.t()}
  def correct_session_feedback(%Scope{user: %User{id: user_id}}, session_id, attrs)
      when is_integer(session_id) and is_map(attrs) do
    Repo.immediate_transaction(fn ->
      case Repo.get_by(WorkoutSession, id: session_id, user_id: user_id, state: :completed) do
        nil ->
          Repo.rollback(:not_found)

        session ->
          case session |> WorkoutSession.feedback_changeset(attrs) |> Repo.update() do
            {:ok, corrected} ->
              corrected

            {:error, changeset} ->
              Repo.rollback(changeset)
          end
      end
    end)
  end

  defp persist_completed_session(%User{} = user, changeset, persist)
       when is_function(persist, 1) do
    {changeset, achieved_goal} = attribute_achieved_goal(user, changeset)

    case persist.(changeset) do
      {:ok, %WorkoutSession{} = completed} ->
        case mark_goal_achieved(achieved_goal) do
          :ok -> completed
          {:error, %Ecto.Changeset{} = goal_changeset} -> Repo.rollback(goal_changeset)
        end

      {:error, %Ecto.Changeset{} = changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp attribute_achieved_goal(%User{} = user, changeset) do
    if changeset.valid? do
      burpee_type = Ecto.Changeset.get_field(changeset, :burpee_type)
      count = Ecto.Changeset.get_field(changeset, :burpee_count_actual)
      duration = Ecto.Changeset.get_field(changeset, :duration_sec_actual)
      completed_at = Ecto.Changeset.get_field(changeset, :completed_at)
      goal = Goals.get_active_goal(Scope.for_user(user), burpee_type)

      if goal && goal_achieved_by_completion?(goal, count, duration, completed_at, user.timezone) do
        {Ecto.Changeset.put_change(changeset, :goal_id, goal.id), goal}
      else
        {changeset, nil}
      end
    else
      {changeset, nil}
    end
  end

  defp goal_achieved_by_completion?(
         %Goal{burpee_count_target: target, date_baseline: baseline},
         count,
         duration,
         %DateTime{} = completed_at,
         timezone
       )
       when is_integer(count) and count >= target and is_integer(duration) do
    duration in Goal.session_duration_sec() and
      case UserTime.local_date(completed_at, timezone) do
        {:ok, completed_date} -> Date.compare(completed_date, baseline) != :lt
        {:error, _reason} -> false
      end
  end

  defp goal_achieved_by_completion?(%Goal{}, _count, _duration, _completed_at, _timezone),
    do: false

  defp mark_goal_achieved(nil), do: :ok

  defp mark_goal_achieved(%Goal{} = goal) do
    case Goals.mark_achieved(goal) do
      {:ok, %Goal{}} -> :ok
      {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
    end
  end

  defp apply_session_capture(changeset, :timed) do
    Ecto.Changeset.change(changeset,
      capture_mode: :timed,
      cadence_ms: nil,
      target_pace_sec: nil,
      pace_consistency: nil
    )
  end

  defp apply_session_capture(changeset, :logged) do
    Ecto.Changeset.change(changeset,
      capture_mode: :logged,
      cadence_ms: nil,
      target_pace_sec: nil,
      pace_consistency: nil
    )
  end

  defp apply_session_capture(changeset, :manual_correction),
    do: apply_tracked_session_mode(changeset, :manual_correction)

  defp apply_session_capture(changeset, {:trusted, cadence, target_pace}),
    do: apply_tracked_session_mode(changeset, {:trusted, cadence, target_pace})

  defp apply_session_capture(changeset, %{mode: :tracked} = capture) do
    apply_session_capture(
      changeset,
      {:trusted, Map.get(capture, :cadence_ms, []), Map.get(capture, :target_pace_sec)}
    )
  end

  defp apply_session_capture(changeset, %{mode: :timed}),
    do: apply_session_capture(changeset, :timed)

  defp apply_session_capture(changeset, %{mode: :logged}),
    do: apply_session_capture(changeset, :logged)

  defp apply_session_capture(changeset, _invalid) do
    Ecto.Changeset.add_error(changeset, :capture_mode, "is invalid")
  end

  defp maybe_with_snapshot_deviation(changeset, %WorkoutSession{
         source_kind: :plan,
         program_snapshot: program_snapshot
       })
       when is_map(program_snapshot) do
    with_program_deviation_fields(changeset, program_snapshot)
  end

  defp maybe_with_snapshot_deviation(changeset, %WorkoutSession{}), do: changeset

  defp session_now, do: DateTime.utc_now(:second)

  @doc """
  List sessions for a user, most recent first. Optional `burpee_type`
  filter.
  """
  @spec list_sessions(Scope.t()) :: [WorkoutSession.t()]
  def list_sessions(%Scope{user: %User{id: user_id}}) do
    Repo.all(
      from(session in WorkoutSession,
        where: session.user_id == ^user_id and session.state == :completed,
        order_by: [desc: session.completed_at, desc: session.id]
      )
    )
  end

  @spec list_sessions(Scope.t(), atom) :: [WorkoutSession.t()]
  def list_sessions(%Scope{user: %User{id: user_id}}, burpee_type) when is_atom(burpee_type) do
    Repo.all(
      from(session in WorkoutSession,
        where:
          session.user_id == ^user_id and session.state == :completed and
            session.burpee_type == ^burpee_type,
        order_by: [desc: session.completed_at, desc: session.id]
      )
    )
  end

  @doc "Completed sessions from `since` on, most recent first."
  @spec list_sessions_since(Scope.t(), DateTime.t()) :: [WorkoutSession.t()]
  def list_sessions_since(%Scope{user: %User{id: user_id}}, %DateTime{} = since) do
    since = DateTime.truncate(since, :second)

    Repo.all(
      from(session in WorkoutSession,
        where:
          session.user_id == ^user_id and session.state == :completed and
            session.completed_at >= ^since,
        order_by: [desc: session.completed_at, desc: session.id]
      )
    )
  end

  @doc """
  The level the scope holds on `today`, read from only the sessions recent enough to hold
  one (`Levels.lookback_days/0`).
  """
  @spec current_level(Scope.t(), Date.t()) :: atom()
  def current_level(%Scope{user: %User{id: user_id}}, %Date{} = today \\ Date.utc_today()) do
    since = DateTime.new!(Date.add(today, -Levels.lookback_days()), ~T[00:00:00])

    Repo.all(
      from(session in WorkoutSession,
        where:
          session.user_id == ^user_id and session.state == :completed and
            session.completed_at >= ^since,
        select:
          map(session, [
            :id,
            :burpee_type,
            :burpee_count_actual,
            :duration_sec_actual,
            :completed_at
          ])
      )
    )
    |> Levels.current_level(today)
  end

  @doc "Returns the latest 16 non-warmup sessions used by coach memory and generation."
  @spec list_recent_training_sessions(Scope.t()) :: [WorkoutSession.t()]
  def list_recent_training_sessions(%Scope{user: %User{id: user_id}}) do
    Repo.all(
      from(session in WorkoutSession,
        where:
          session.user_id == ^user_id and session.state == :completed and
            (is_nil(session.tags) or session.tags != "warmup"),
        order_by: [desc: session.completed_at, desc: session.id],
        limit: 16
      )
    )
    |> preload_session_execution_refs()
  end

  defp preload_session_execution_refs(sessions) when is_list(sessions), do: sessions

  @doc """
  Cursor-based paginated completed sessions. Returns `{sessions, has_more?}`.

  Pass `before: {completed_at, id}` using the final row from the prior page.
  The compound cursor matches the descending `completed_at, id` ordering, so
  sessions sharing a completion timestamp are neither skipped nor repeated.
  Malformed cursors return `{:error, :invalid_cursor}`.
  """
  @spec list_sessions_page(Scope.t(), pos_integer()) ::
          {[WorkoutSession.t()], boolean()} | {:error, :invalid_cursor}
  @spec list_sessions_page(Scope.t(), pos_integer(), keyword()) ::
          {[WorkoutSession.t()], boolean()} | {:error, :invalid_cursor}
  def list_sessions_page(%Scope{user: %User{id: user_id}}, limit, opts \\ []) do
    query =
      from(s in WorkoutSession,
        where: s.user_id == ^user_id and s.state == :completed,
        order_by: [desc: s.completed_at, desc: s.id],
        limit: ^(limit + 1),
        preload: [:plan, :goal]
      )
      |> filter_sessions(Keyword.get(opts, :filters, %{}))

    case Keyword.fetch(opts, :before) do
      :error ->
        session_page(query, limit)

      {:ok, {%DateTime{} = completed_at, id}} when is_integer(id) and id > 0 ->
        query
        |> where(
          [s],
          s.completed_at < ^completed_at or
            (s.completed_at == ^completed_at and s.id < ^id)
        )
        |> session_page(limit)

      {:ok, _malformed_cursor} ->
        {:error, :invalid_cursor}
    end
  end

  # Filters a caller has already validated: a UTC window, type, workout, tags (any of),
  # capture mode, actual reps/duration ranges, canonical warmup and a trusted cutoff.
  defp filter_sessions(query, filters) do
    Enum.reduce(filters, query, fn
      {:as_of, %DateTime{} = at}, q -> where(q, [s], s.completed_at <= ^at)
      {:from, %DateTime{} = at}, q -> where(q, [s], s.completed_at >= ^at)
      {:before, %DateTime{} = at}, q -> where(q, [s], s.completed_at < ^at)
      {:burpee_type, type}, q -> where(q, [s], s.burpee_type == ^type)
      {:capture_mode, mode}, q -> where(q, [s], s.capture_mode == ^mode)
      {:plan_id, id}, q -> where(q, [s], s.plan_id == ^id)
      {:name, name}, q -> where(q, [s], like(s.display_name_snapshot, ^"%#{name}%"))
      {:min_reps, reps}, q -> where(q, [s], s.burpee_count_actual >= ^reps)
      {:max_reps, reps}, q -> where(q, [s], s.burpee_count_actual <= ^reps)
      {:min_duration_sec, seconds}, q -> where(q, [s], s.duration_sec_actual >= ^seconds)
      {:max_duration_sec, seconds}, q -> where(q, [s], s.duration_sec_actual <= ^seconds)
      {:warmup, "include"}, q -> q
      {:warmup, "only"}, q -> where(q, [s], s.tags == "warmup")
      {:warmup, "exclude"}, q -> where(q, [s], is_nil(s.tags) or s.tags != "warmup")
      {:tags, tags}, q -> where(q, [s], ^any_tag(tags))
    end)
  end

  # Tags are stored comma-separated, e.g. "sore,heat".
  defp any_tag(tags) do
    Enum.reduce(tags, dynamic(false), fn tag, acc ->
      dynamic(
        [s],
        ^acc or like(fragment("',' || replace(?, ' ', '') || ','", s.tags), ^"%,#{tag},%")
      )
    end)
  end

  defp session_page(query, limit) do
    rows = Repo.all(query)
    has_more = length(rows) > limit
    {Enum.take(rows, limit), has_more}
  end

  @doc """
  All sessions for a user + burpee type suitable for progress charting:
  burpee_count_actual > 0 and duration_sec_actual > 0, ordered oldest first.
  """
  @spec get_session(Scope.t(), integer) :: WorkoutSession.t() | nil
  def get_session(%Scope{user: %User{id: user_id}}, id) when is_integer(id) and id > 0 do
    Repo.one(
      from(s in WorkoutSession,
        where: s.user_id == ^user_id and s.id == ^id,
        preload: [:plan, :goal]
      )
    )
  end

  def get_session(%Scope{}, _invalid_id), do: nil

  @doc """
  The latest completed camera session of the same program before `session`, or nil: what
  "the last time you did this workout" compares against.
  """
  @spec previous_same_program(Scope.t(), WorkoutSession.t()) :: WorkoutSession.t() | nil
  def previous_same_program(
        %Scope{user: %User{id: user_id}},
        %WorkoutSession{content_hash: hash, completed_at: %DateTime{} = at, id: id}
      )
      when is_binary(hash) do
    Repo.one(
      from(s in WorkoutSession,
        where:
          s.user_id == ^user_id and s.state == :completed and s.content_hash == ^hash and
            s.capture_mode == :tracked and not is_nil(s.kept_up) and
            (s.completed_at < ^at or (s.completed_at == ^at and s.id < ^id)),
        order_by: [desc: s.completed_at, desc: s.id],
        limit: 1
      )
    )
  end

  def previous_same_program(%Scope{}, _session), do: nil

  defp apply_tracked_session_mode(changeset, :manual_correction) do
    Ecto.Changeset.change(changeset,
      capture_mode: :tracked,
      cadence_ms: nil,
      target_pace_sec: nil,
      pace_consistency: nil
    )
  end

  # Pace consistency is derived from the cadence and the program with the session's fatigue.
  defp apply_tracked_session_mode(changeset, {:trusted, cadence, target_pace}) do
    changeset
    |> validate_tracked_capture(cadence)
    |> Ecto.Changeset.change(
      capture_mode: :tracked,
      cadence_ms: Jason.encode!(cadence),
      target_pace_sec: parse_optional_float(target_pace)
    )
  end

  @doc """
  Delete a completed session for a user.

  Linked tracked capture runs are deleted first so stored pose traces are not
  left behind after removing an accidental saved session.
  """
  @spec delete_session(Scope.t(), integer() | WorkoutSession.t()) ::
          {:ok, WorkoutSession.t()} | {:error, Ecto.Changeset.t() | :not_found}
  def delete_session(%Scope{user: %User{id: user_id}} = scope, session_id)
      when is_integer(session_id) do
    case Repo.get_by(WorkoutSession, id: session_id, user_id: user_id) do
      nil -> {:error, :not_found}
      session -> delete_session(scope, session)
    end
  end

  def delete_session(
        %Scope{user: %User{id: user_id}},
        %WorkoutSession{user_id: user_id} = session
      ) do
    result =
      Repo.transaction(fn ->
        Repo.delete_all(
          from(run in PoseCaptureRun,
            where: run.user_id == ^user_id and run.workout_session_id == ^session.id
          )
        )

        BurpeeTrainer.Queue.release_for_session(session.id)

        case Repo.delete(session) do
          {:ok, deleted} -> deleted
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)

    case result do
      {:ok, deleted} -> {:ok, deleted}
      {:error, reason} -> {:error, reason}
    end
  end

  def delete_session(%Scope{}, %WorkoutSession{}), do: {:error, :not_found}

  @doc """
  Discard a session the user started but does not want kept. Only a started session;
  once completed it is history, deleted through `delete_session/2`.
  """
  @spec discard_started_session(Scope.t(), integer()) ::
          {:ok, WorkoutSession.t()} | {:error, Ecto.Changeset.t() | :not_found}
  def discard_started_session(%Scope{user: %User{id: user_id}} = scope, session_id)
      when is_integer(session_id) do
    case Repo.get_by(WorkoutSession, id: session_id, user_id: user_id, state: :started) do
      nil -> {:error, :not_found}
      session -> delete_session(scope, session)
    end
  end

  # ---------------------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------------------

  # ---------------------------------------------------------------------------
  # Gamification — push-up score, personal bests, milestone detection
  # ---------------------------------------------------------------------------

  @doc """
  Presents milestones for a completed session and updates aggregate bests.

  Goal attribution is read-only here: completion already persisted `goal_id`
  and the achieved goal atomically with the session transition.
  """
  @spec session_milestones(Scope.t(), WorkoutSession.t()) :: [map]
  @spec session_milestones(Scope.t(), WorkoutSession.t(), Date.t() | nil) :: [map]
  def session_milestones(
        %Scope{user: %User{id: user_id, timezone: timezone}},
        %WorkoutSession{state: :completed, completed_at: %DateTime{} = completed_at} = session,
        today \\ nil
      ) do
    {:ok, completed_date} = UserTime.local_date(completed_at, timezone)
    today = today || completed_date

    before_sessions =
      user_id
      |> scoring_sessions_before(completed_at)
      |> localize_scoring_sessions(timezone)

    after_sessions =
      before_sessions ++
        localize_scoring_sessions([scoring_session_map(session)], timezone)

    week_date = completed_date
    stats = gamification_stats_before(before_sessions)

    session_pushups = Scoring.session_pushups(session_map(session))
    week_after = Scoring.week_pushups(after_sessions, week_date)
    week_before = Scoring.week_pushups(before_sessions, week_date)
    lifetime_after = Scoring.total_pushups(after_sessions)

    {pace, pace_qualifies?} = session_pace(session)

    input = %{
      level_before: Levels.current_level(before_sessions, today),
      level_after: Levels.current_level(after_sessions, today),
      week_pushups_before: week_before,
      week_pushups_after: week_after,
      best_week_pushups_before: stats.best_week_pushups,
      session_pushups: session_pushups,
      best_session_pushups_before: stats.best_session_pushups,
      session_pace: pace,
      session_qualifies_pace?: pace_qualifies?,
      best_pace_before: stats.best_pace_sec_per_burpee,
      lifetime_after: lifetime_after,
      lifetime_milestone_before: stats.lifetime_pushup_milestone,
      balanced_before?: Scoring.balanced_week?(week_sessions(before_sessions, week_date)),
      balanced_after?: Scoring.balanced_week?(week_sessions(after_sessions, week_date)),
      goal: attributed_goal(user_id, session, today),
      days_since_last: session.days_since_last
    }

    events = Milestones.detect(input)

    unless future_completed_session?(user_id, completed_at) do
      persist_bests(user_id, today, %{
        week_after: week_after,
        best_week: stats.best_week_pushups,
        session_pushups: session_pushups,
        best_session: stats.best_session_pushups,
        pace: pace,
        pace_qualifies?: pace_qualifies?,
        best_pace: stats.best_pace_sec_per_burpee,
        lifetime_after: lifetime_after,
        lifetime_milestone: stats.lifetime_pushup_milestone
      })
    end

    events
  end

  defp attributed_goal(user_id, %WorkoutSession{goal_id: goal_id}, today)
       when is_integer(goal_id) do
    case Repo.get_by(Goal, id: goal_id, user_id: user_id, status: :achieved) do
      %Goal{} = goal ->
        %{
          burpee_type: goal.burpee_type,
          target: goal.burpee_count_target,
          deadline: deadline_category(today, goal.date_target)
        }

      nil ->
        nil
    end
  end

  defp attributed_goal(_user_id, %WorkoutSession{}, _today), do: nil

  defp deadline_category(today, target) do
    case Date.compare(today, target) do
      :lt -> :early
      :eq -> :on_time
      :gt -> :late
    end
  end

  defp session_pace(%WorkoutSession{burpee_count_actual: count, duration_sec_actual: duration})
       when is_integer(count) and is_integer(duration) and count > 0 and duration > 0 do
    qualifies? = duration <= @pace_pr_max_duration and count >= @pace_pr_min_count
    {duration / count, qualifies?}
  end

  defp session_pace(_), do: {nil, false}

  defp week_sessions(sessions, date) do
    week_start = Date.beginning_of_week(date, :monday)

    Enum.filter(sessions, fn session ->
      session_date = DateTime.to_date(session.completed_at)
      Date.beginning_of_week(session_date, :monday) == week_start
    end)
  end

  defp future_completed_session?(user_id, completed_at) do
    Repo.exists?(
      from(s in WorkoutSession,
        where:
          s.user_id == ^user_id and s.state == :completed and
            s.completed_at > ^completed_at
      )
    )
  end

  defp scoring_sessions_before(user_id, completed_at) do
    Repo.all(
      from(s in WorkoutSession,
        where:
          s.user_id == ^user_id and s.state == :completed and
            s.completed_at < ^completed_at,
        select: %{
          id: s.id,
          burpee_type: s.burpee_type,
          burpee_count_actual: s.burpee_count_actual,
          duration_sec_actual: s.duration_sec_actual,
          completed_at: s.completed_at,
          tags: s.tags
        }
      )
    )
  end

  defp scoring_session_map(%WorkoutSession{} = session) do
    %{
      id: session.id,
      burpee_type: session.burpee_type,
      burpee_count_actual: session.burpee_count_actual,
      duration_sec_actual: session.duration_sec_actual,
      completed_at: session.completed_at,
      tags: session.tags
    }
  end

  defp localize_scoring_sessions(sessions, timezone) do
    Enum.map(sessions, fn session ->
      local_completed_at = DateTime.shift_zone!(session.completed_at, timezone)
      %{session | completed_at: local_completed_at}
    end)
  end

  defp gamification_stats_before(sessions) do
    session_pushups = Enum.map(sessions, &Scoring.session_pushups/1)
    lifetime = Enum.sum(session_pushups)

    best_week =
      sessions
      |> Enum.group_by(&Date.beginning_of_week(DateTime.to_date(&1.completed_at), :monday))
      |> Enum.map(fn {_week, week_sessions} ->
        week_sessions |> Enum.map(&Scoring.session_pushups/1) |> Enum.sum()
      end)
      |> max_or_zero()

    best_pace =
      sessions
      |> Enum.flat_map(fn session ->
        count = session.burpee_count_actual
        duration = session.duration_sec_actual

        if is_integer(count) and count >= @pace_pr_min_count and is_integer(duration) and
             duration > 0 and duration <= @pace_pr_max_duration,
           do: [duration / count],
           else: []
      end)
      |> min_or_nil()

    %{
      best_week_pushups: best_week,
      best_session_pushups: max_or_zero(session_pushups),
      best_pace_sec_per_burpee: best_pace,
      lifetime_pushup_milestone:
        Milestones.lifetime_milestones()
        |> Enum.filter(&(&1 <= lifetime))
        |> max_or_zero()
    }
  end

  defp max_or_zero([]), do: 0
  defp max_or_zero(values), do: Enum.max(values)
  defp min_or_nil([]), do: nil
  defp min_or_nil(values), do: Enum.min(values)

  defp session_map(%WorkoutSession{} = s) do
    %{
      burpee_type: s.burpee_type,
      burpee_count_actual: s.burpee_count_actual,
      duration_sec_actual: s.duration_sec_actual,
      tags: s.tags
    }
  end

  defp persist_bests(user_id, today, data) do
    today_str = Date.to_iso8601(today)
    changes = %{}

    changes =
      if data.week_after > data.best_week,
        do:
          Map.merge(changes, %{
            best_week_pushups: data.week_after,
            best_week_pushups_on: today_str
          }),
        else: changes

    changes =
      if data.session_pushups > data.best_session,
        do:
          Map.merge(changes, %{
            best_session_pushups: data.session_pushups,
            best_session_pushups_on: today_str
          }),
        else: changes

    changes =
      if data.pace_qualifies? and is_number(data.pace) and
           (is_nil(data.best_pace) or data.pace < data.best_pace),
         do: Map.merge(changes, %{best_pace_sec_per_burpee: data.pace, best_pace_on: today_str}),
         else: changes

    new_milestone =
      case Enum.filter(
             Milestones.lifetime_milestones(),
             &(&1 > data.lifetime_milestone and &1 <= data.lifetime_after)
           ) do
        [] -> nil
        crossed -> Enum.max(crossed)
      end

    changes =
      if new_milestone,
        do: Map.put(changes, :lifetime_pushup_milestone, new_milestone),
        else: changes

    if changes != %{}, do: upsert_gamification_stats(user_id, changes)
    :ok
  end

  defp upsert_gamification_stats(user_id, changes) do
    now = DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

    row =
      changes
      |> Map.put(:user_id, user_id)
      |> Map.put(:updated_at, now)

    Repo.insert_all("user_stats", [row],
      on_conflict: {:replace, Map.keys(changes) ++ [:updated_at]},
      conflict_target: :user_id
    )
  end

  # ---------------------------------------------------------------------------
  # Derived session fields (private)
  # ---------------------------------------------------------------------------

  # If the changeset is invalid skip the DB lookups — the insert will fail
  # anyway and we don't want to charge unnecessary queries.
  defp validate_tracked_capture(changeset, cadence) do
    reps = Ecto.Changeset.get_field(changeset, :burpee_count_actual)
    duration_sec = Ecto.Changeset.get_field(changeset, :duration_sec_actual)

    changeset
    |> validate_cadence_values(cadence)
    |> validate_cadence_length(cadence, reps)
    |> validate_cadence_duration(cadence, duration_sec)
  end

  defp validate_cadence_values(changeset, cadence) do
    if valid_cadence_values?(cadence),
      do: changeset,
      else:
        Ecto.Changeset.add_error(
          changeset,
          :cadence_ms,
          "must be monotonic non-negative timestamps"
        )
  end

  defp valid_cadence_values?(cadence) do
    is_list(cadence) and
      Enum.all?(cadence, &(is_integer(&1) and &1 >= 0)) and
      cadence == Enum.sort(cadence)
  end

  defp validate_cadence_length(changeset, cadence, reps) when is_integer(reps) do
    if length(cadence) == reps,
      do: changeset,
      else: Ecto.Changeset.add_error(changeset, :cadence_ms, "must contain one timestamp per rep")
  end

  defp validate_cadence_length(changeset, _cadence, _reps), do: changeset

  defp validate_cadence_duration(changeset, [], _duration_sec), do: changeset

  defp validate_cadence_duration(changeset, cadence, duration_sec)
       when is_integer(duration_sec) do
    if List.last(cadence) <= duration_sec * 1000,
      do: changeset,
      else:
        Ecto.Changeset.add_error(changeset, :cadence_ms, "must finish within session duration")
  end

  defp validate_cadence_duration(changeset, _cadence, _duration_sec), do: changeset

  defp parse_optional_float(nil), do: nil
  defp parse_optional_float(value) when is_float(value), do: value
  defp parse_optional_float(value) when is_integer(value), do: value / 1

  defp parse_optional_float(value) when is_binary(value) do
    case Float.parse(value) do
      {parsed, ""} -> parsed
      _ -> nil
    end
  end

  defp with_program_deviation_fields(changeset, program_snapshot) when is_map(program_snapshot) do
    if changeset.valid? do
      Ecto.Changeset.change(
        changeset,
        compute_program_deviation_fields(changeset, program_snapshot)
      )
    else
      changeset
    end
  end

  defp compute_program_deviation_fields(changeset, program_snapshot) do
    actual_reps = Ecto.Changeset.get_field(changeset, :burpee_count_actual)
    actual_duration = Ecto.Changeset.get_field(changeset, :duration_sec_actual)
    target_reps = Ecto.Changeset.get_field(changeset, :burpee_count_planned)
    target_duration = Ecto.Changeset.get_field(changeset, :duration_sec_planned)

    fatigue =
      changeset
      |> Ecto.Changeset.get_field(:cadence_ms)
      |> Fatigue.for_session(program_snapshot)

    %{
      reps_delta: reps_delta(actual_reps, target_reps),
      shortened: shortened?(actual_duration, target_duration),
      prescribed_sets_completed: prescribed_sets_completed(program_snapshot, actual_reps)
    }
    |> Map.merge(fatigue_fields(fatigue))
  end

  @doc "A `Workouts.Fatigue` result as the session's columns."
  @spec fatigue_fields(Fatigue.t()) :: map()
  def fatigue_fields(fatigue) do
    %{
      recovery_delta_sec: fatigue.recovery_delta_sec,
      pace_delta_sec: fatigue.pace_delta_sec,
      fatigue_coverage: fatigue.coverage,
      fatigue_decline: fatigue.decline,
      slip_at_sec: fatigue.slip_at_sec,
      kept_up: fatigue.kept_up,
      pace_consistency: fatigue.consistency
    }
  end

  defp reps_delta(actual_reps, target_reps)
       when is_integer(actual_reps) and is_integer(target_reps),
       do: actual_reps - target_reps

  defp reps_delta(_actual_reps, _target_reps), do: nil

  defp shortened?(actual_duration, target_duration)
       when is_integer(actual_duration) and is_integer(target_duration),
       do: actual_duration < target_duration

  defp shortened?(_actual_duration, _target_duration), do: nil

  defp prescribed_sets_completed(program_snapshot, actual_reps)
       when is_map(program_snapshot) and is_integer(actual_reps) and actual_reps >= 0 do
    program_snapshot
    |> program_work_events()
    |> Enum.reduce_while({0, actual_reps}, fn %{reps: reps}, {completed, remaining_reps} ->
      if remaining_reps >= reps do
        {:cont, {completed + 1, remaining_reps - reps}}
      else
        {:halt, {completed, remaining_reps}}
      end
    end)
    |> elem(0)
  end

  defp prescribed_sets_completed(_program_snapshot, _actual_reps), do: nil

  defp program_work_events(program_snapshot) when is_map(program_snapshot) do
    program_snapshot
    |> program_events()
    |> Enum.filter(&match?(%{kind: :work}, &1))
  end

  defp program_events(program_snapshot) when is_map(program_snapshot) do
    program_snapshot
    |> field_value(:events)
    |> List.wrap()
    |> Enum.flat_map(fn
      event when is_map(event) -> [execution_program_event(event)]
      _other -> []
    end)
  end

  defp execution_program_event(event) do
    case field_value(event, :kind) do
      kind when kind in ["work", :work] ->
        %{
          kind: :work,
          reps: field_value(event, :reps),
          sec_per_rep: execution_program_sec_per_rep(event)
        }

      kind when kind in ["rest", :rest] ->
        %{
          kind: :rest,
          duration_sec: execution_program_rest_duration(event)
        }

      _other ->
        %{kind: :unknown}
    end
  end

  defp execution_program_sec_per_rep(event) do
    case field_value(event, :sec_per_rep_us) do
      value when is_integer(value) -> value / 1_000_000
      _other -> 0.0
    end
  end

  defp execution_program_rest_duration(event) do
    case field_value(event, :duration_ms) do
      value when is_integer(value) -> div(value, 1_000)
      _other -> 0
    end
  end

  defp with_derived_session_fields(changeset, user_id, timezone) do
    if changeset.valid? do
      burpee_type = Ecto.Changeset.get_field(changeset, :burpee_type)
      derived = compute_session_derived_fields(user_id, burpee_type, changeset, timezone)
      Ecto.Changeset.change(changeset, derived)
    else
      changeset
    end
  end

  defp compute_session_derived_fields(user_id, burpee_type, changeset, timezone) do
    count = Ecto.Changeset.get_field(changeset, :burpee_count_actual)
    duration = Ecto.Changeset.get_field(changeset, :duration_sec_actual)
    completed_at = Ecto.Changeset.get_field(changeset, :completed_at)

    rate =
      if is_integer(count) and is_integer(duration) and duration > 0,
        do: count / duration * 60

    local_completed_at =
      (completed_at || DateTime.utc_now())
      |> DateTime.shift_zone!(timezone)

    session_date = DateTime.to_date(local_completed_at)
    bucket_hour = local_completed_at.hour
    prev = fetch_prev_session(user_id, burpee_type, completed_at)

    days_since =
      if prev do
        {:ok, previous_date} = UserTime.local_date(prev.completed_at, timezone)
        Date.diff(session_date, previous_date)
      end

    rate_delta =
      if prev && is_number(rate) && is_number(prev.rate_per_min_actual),
        do: rate - prev.rate_per_min_actual

    %{
      rate_per_min_actual: rate,
      time_of_day_bucket: time_of_day_bucket(bucket_hour),
      days_since_last: days_since,
      rate_delta: rate_delta,
      rate_avg_rolling_3: compute_rate_rolling(user_id, burpee_type, rate, completed_at)
    }
  end

  defp fetch_prev_session(user_id, burpee_type, completed_at) do
    Repo.one(
      from(s in WorkoutSession,
        where:
          s.user_id == ^user_id and s.burpee_type == ^burpee_type and
            s.state == :completed and s.completed_at < ^completed_at,
        order_by: [desc: s.completed_at, desc: s.id],
        limit: 1
      )
    )
  end

  defp compute_rate_rolling(_user_id, _burpee_type, nil, _completed_at), do: nil

  defp compute_rate_rolling(user_id, burpee_type, current_rate, completed_at) do
    prev_rates =
      Repo.all(
        from(s in WorkoutSession,
          where:
            s.user_id == ^user_id and s.burpee_type == ^burpee_type and
              s.state == :completed and s.completed_at < ^completed_at and
              not is_nil(s.rate_per_min_actual),
          order_by: [desc: s.completed_at, desc: s.id],
          limit: 2,
          select: s.rate_per_min_actual
        )
      )

    # Oldest first, then current session — EMA gives more weight to recent.
    ema(Enum.reverse(prev_rates) ++ [current_rate], 0.5)
  end

  defp ema([r], _alpha), do: r

  defp ema([r | rest], alpha) do
    Enum.reduce(rest, r, fn rate, acc -> alpha * rate + (1.0 - alpha) * acc end)
  end

  defp time_of_day_bucket(hour) do
    cond do
      hour in 6..11 -> "morning"
      hour in 12..16 -> "afternoon"
      hour in 17..20 -> "evening"
      true -> "night"
    end
  end

  @doc "Idempotently publish canonical content under an owner-bound approval key."
  def commit_approved_workout(%Scope{user: %User{} = user}, definition, text, opts)
      when is_list(opts) do
    key = Keyword.fetch!(opts, :approval_key)
    immediate_lifecycle_transaction(fn -> approved_workout(user, definition, text, key) end)
  end

  @doc """
  Publishes `definition` in place of an owned published plan, in one transaction: the new
  plan is published, every planned queue item of the old one moves to it, and the old one
  is archived.
  Sessions keep their own snapshot. Built-in plans are never replaced.
  """
  @spec replace_plan(Scope.t(), pos_integer(), map(), String.t()) ::
          {:ok, WorkoutPlan.t()} | {:error, Error.t()}
  def replace_plan(%Scope{user: %User{id: user_id} = user}, plan_id, definition, text)
      when is_integer(plan_id) and is_map(definition) and is_binary(text) do
    immediate_lifecycle_transaction(fn ->
      with {:ok, old} <- published_plan_for_archive(user_id, plan_id),
           {:ok, new} <- approved_workout(user, definition, text, Ecto.UUID.generate()) do
        BurpeeTrainer.Queue.repoint_plan(user_id, old.id, new.id)

        with {:ok, _archived} <- archive_owned_plan(user, old.id), do: {:ok, new}
      end
    end)
  end

  def replace_plan(%Scope{}, plan_id, _definition, _text),
    do: {:error, Error.new(:source_unavailable, %{plan_id: plan_id})}

  defp approved_workout(user, definition, text, key) do
    case Repo.get_by(WorkoutPlan, approval_key: key) do
      %WorkoutPlan{user_id: id, definition_json: ^definition} = plan when id == user.id ->
        with :ok <- verify_stored_draft(plan), do: {:ok, plan}

      %WorkoutPlan{} ->
        {:error, Error.new(:design_workspace_changed)}

      nil ->
        with true <- is_binary(key) and byte_size(key) in 1..200,
             {:ok, content} <-
               canonical_draft_content(%{definition: definition, request_text: text}),
             {:ok, draft} <-
               %WorkoutPlan{user_id: user.id, origin: :user, state: :draft, approval_key: key}
               |> WorkoutPlan.new_draft_changeset(content)
               |> Repo.insert()
               |> normalize_plan_write() do
          publish_draft(user, draft.id)
        else
          false -> {:error, Error.new(:design_workspace_changed)}
          {:error, error} -> {:error, error}
        end
    end
  end
end
