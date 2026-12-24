defmodule BurpeeTrainer.Queue do
  @moduledoc """
  The owner's queue of dated workouts. An agent or the owner schedules an item; it stays
  planned until its session is saved, a later pick by hand replaces it (undone), or the
  agent skips it. Nothing is deleted, so the agent sees what was replaced. A workout not done
  on its day moves to the next (`move_missed/3`).

  A day holds one workout picked by hand: picking another undoes the earlier pick. Within a
  day the item scheduled last comes first, so a pick by hand goes ahead of the coach's.
  """

  use Ecto.Schema
  import Ecto.Query

  alias BurpeeTrainer.Accounts.{Scope, User}
  alias BurpeeTrainer.Queue.{Draft, Error, Item, Shift}
  alias BurpeeTrainer.{Repo, Workouts}
  alias BurpeeTrainer.Workouts.{WorkoutSession, WorkoutVideo}

  schema "queue_items" do
    field :user_id, :integer
    field :workout_plan_id, :integer
    field :workout_video_id, :integer
    field :scheduled_on, :date
    field :source, Ecto.Enum, values: [:coach, :manual]
    field :agent, :string
    field :reason, :string
    field :review, :string
    field :status, Ecto.Enum, values: [:planned, :done, :skipped, :undone], default: :planned
    field :session_id, :integer
    timestamps(type: :utc_datetime, updated_at: false)
  end

  @spec schedule(Scope.t(), Draft.t()) :: {:ok, Item.t()} | {:error, Error.t()}
  def schedule(%Scope{user: %User{id: user_id}} = scope, %Draft{} = draft) do
    if workout_available?(scope, draft.workout) do
      {:ok, row} = Repo.transaction(fn -> insert(user_id, draft) end)
      {:ok, item(row)}
    else
      {:error, Error.new(:workout_unavailable, %{workout: draft.workout})}
    end
  end

  defp insert(user_id, %Draft{workout: {kind, workout_id}} = draft) do
    {source, agent} = source_columns(draft.source)
    if source == :manual, do: undo_manual_picks(user_id, draft.scheduled_on)

    Repo.insert!(%__MODULE__{
      user_id: user_id,
      workout_plan_id: if(kind == :plan, do: workout_id),
      workout_video_id: if(kind == :video, do: workout_id),
      scheduled_on: draft.scheduled_on,
      source: source,
      agent: agent,
      reason: draft.reason,
      review: draft.review
    })
  end

  defp source_columns(:manual), do: {:manual, nil}
  defp source_columns({:coach, agent}), do: {:coach, agent}

  @doc "One of the owner's items, whatever became of it."
  @spec fetch(Scope.t(), pos_integer()) :: {:ok, Item.t()} | {:error, Error.t()}
  def fetch(%Scope{user: %User{id: user_id}}, id) when is_integer(id) do
    case Repo.one(from q in __MODULE__, where: q.id == ^id and q.user_id == ^user_id) do
      nil -> {:error, Error.new(:item_not_found, %{id: id})}
      row -> {:ok, item(row)}
    end
  end

  @doc "The planned items dated `date` or later: earliest day first, and within a day the one scheduled last."
  @spec planned_from(Scope.t(), Date.t()) :: [Item.t()]
  def planned_from(%Scope{user: %User{id: user_id}}, %Date{} = date) do
    Repo.all(
      from q in __MODULE__,
        where: q.user_id == ^user_id and q.status == :planned and q.scheduled_on >= ^date,
        order_by: [asc: q.scheduled_on, desc: q.id]
    )
    |> Enum.map(&item/1)
  end

  @doc "Every item dated `date` or later, whatever became of it, in the same order."
  @spec items_from(Scope.t(), Date.t()) :: [Item.t()]
  def items_from(%Scope{user: %User{id: user_id}}, %Date{} = date) do
    Repo.all(
      from q in __MODULE__,
        where: q.user_id == ^user_id and q.scheduled_on >= ^date,
        order_by: [asc: q.scheduled_on, desc: q.id]
    )
    |> Enum.map(&item/1)
  end

  @doc """
  Starts a planned item's workout, or resumes the session the item already holds: a
  second screen or a link opened twice gets the same session. The item holds the session
  from here on; saving the session makes the item done (`complete_for_session/1`).

  One transaction: the item cannot be skipped or started again between the read and the
  session being attached to it (`formal/queue`).
  """
  @spec start(Scope.t(), pos_integer(), Ecto.UUID.t()) ::
          {:ok, WorkoutSession.t()} | {:error, Error.t()}
  def start(%Scope{user: %User{id: user_id}} = scope, id, client_session_id)
      when is_integer(id) and is_binary(client_session_id) do
    owned = from q in __MODULE__, where: q.id == ^id and q.user_id == ^user_id

    Repo.immediate_transaction(fn ->
      case Repo.one(owned) do
        %__MODULE__{status: :planned} = row ->
          held_or_started(scope, owned, row, client_session_id)

        nil ->
          Repo.rollback(Error.new(:item_not_found, %{id: id}))

        _not_planned ->
          Repo.rollback(Error.new(:item_not_planned, %{id: id}))
      end
    end)
  end

  defp held_or_started(scope, owned, row, client_session_id) do
    with :none <- held_session(scope, row),
         {:ok, session} <- start_workout(scope, workout(row), client_session_id) do
      {1, _} = Repo.update_all(owned, set: [session_id: session.id])
      session
    else
      {:held, session} -> session
      {:error, _} -> Repo.rollback(Error.new(:workout_unavailable, %{id: row.id}))
    end
  end

  defp held_session(_scope, %__MODULE__{session_id: nil}), do: :none

  defp held_session(scope, %__MODULE__{session_id: session_id}) do
    case Workouts.resume_session(scope, session_id) do
      {:ok, session} -> {:held, session}
      {:error, _} -> :none
    end
  end

  @doc "Makes the item a saved session was started from done. Call it in the session's transaction."
  @spec complete_for_session(pos_integer()) :: :ok
  def complete_for_session(session_id) when is_integer(session_id) do
    Repo.update_all(
      from(q in __MODULE__, where: q.session_id == ^session_id and q.status == :planned),
      set: [status: :done]
    )

    :ok
  end

  @doc "A deleted session never happened: its item is planned again. Call it in the session's transaction."
  @spec release_for_session(pos_integer()) :: :ok
  def release_for_session(session_id) when is_integer(session_id) do
    Repo.update_all(
      from(q in __MODULE__, where: q.session_id == ^session_id),
      set: [status: :planned, session_id: nil]
    )

    :ok
  end

  @doc "An edited workout replaces the old one in every planned item. Call it in the edit's transaction."
  @spec repoint_plan(pos_integer(), pos_integer(), pos_integer()) :: :ok
  def repoint_plan(user_id, old_plan_id, new_plan_id) do
    Repo.update_all(
      from(q in __MODULE__,
        where:
          q.user_id == ^user_id and q.workout_plan_id == ^old_plan_id and q.status == :planned
      ),
      set: [workout_plan_id: new_plan_id]
    )

    :ok
  end

  defp start_workout(scope, {:plan, id}, token), do: Workouts.start_plan(scope, id, token)
  defp start_workout(scope, {:video, id}, token), do: Workouts.start_video(scope, id, token)

  defp undo_manual_picks(user_id, date) do
    Repo.update_all(
      from(q in __MODULE__,
        where:
          q.user_id == ^user_id and q.scheduled_on == ^date and q.source == :manual and
            q.status == :planned
      ),
      set: [status: :undone, session_id: nil]
    )
  end

  @doc """
  Moves this week's workouts not done on their day: each takes the next day from `first_free`
  on and pushes what is planned there (`Queue.Shift`). A workout left without a day before
  the week ends is skipped; none is carried into the next week. A workout that can no longer
  be started takes no day.
  """
  @spec move_missed(Scope.t(), Date.t(), Date.t()) :: :ok
  def move_missed(%Scope{} = scope, %Date{} = today, %Date{} = first_free) do
    # Read first: on almost every read of the queue nothing was missed, and nothing is locked.
    if missed(scope, today, first_free) != [] do
      {:ok, :ok} =
        Repo.immediate_transaction(fn ->
          Enum.each(missed(scope, today, first_free), &move/1)
        end)
    end

    :ok
  end

  defp missed(scope, today, first_free) do
    week_end = Date.end_of_week(today)

    # In date order, so the first says whether any day was missed.
    with [first | _] = planned <- planned_from(scope, Date.beginning_of_week(today)),
         :lt <- Date.compare(first.scheduled_on, today) do
      this_week =
        for item <- planned,
            Date.compare(item.scheduled_on, week_end) != :gt,
            workout_available?(scope, item.workout),
            do: {item.id, item.scheduled_on}

      Shift.changes(this_week, today, first_free, week_end)
    else
      _none_missed -> []
    end
  end

  defp move({id, :no_day_left}), do: change(id, status: :skipped, session_id: nil)
  defp move({id, %Date{} = date}), do: change(id, scheduled_on: date)

  defp change(id, set) do
    {1, _} = Repo.update_all(from(q in __MODULE__, where: q.id == ^id), set: set)
    :ok
  end

  @doc "The agent gives up a planned item; it stays as skipped."
  @spec skip(Scope.t(), pos_integer()) :: {:ok, Item.t()} | {:error, Error.t()}
  def skip(%Scope{} = scope, id) when is_integer(id), do: settle(scope, id, :skipped)

  defp settle(%Scope{user: %User{id: user_id}}, id, status) do
    owned = from q in __MODULE__, where: q.id == ^id and q.user_id == ^user_id

    case Repo.update_all(where(owned, status: :planned),
           set: [status: status, session_id: nil]
         ) do
      {1, _} ->
        {:ok, owned |> Repo.one!() |> item()}

      {0, _} ->
        case Repo.one(owned) do
          nil -> {:error, Error.new(:item_not_found, %{id: id})}
          row -> {:error, Error.new(:item_not_planned, %{id: id, status: item(row).status})}
        end
    end
  end

  defp workout_available?(scope, {:plan, id}),
    do: match?({:ok, _}, Workouts.get_library_plan(scope, id))

  defp workout_available?(_scope, {:video, id}),
    do: Repo.exists?(from v in WorkoutVideo, where: v.id == ^id and v.available)

  defp item(%__MODULE__{} = row) do
    %Item{
      id: row.id,
      workout: workout(row),
      scheduled_on: row.scheduled_on,
      source: if(row.source == :coach, do: {:coach, row.agent}, else: :manual),
      reason: row.reason,
      review: row.review,
      status: if(row.status == :done, do: {:done, row.session_id}, else: row.status)
    }
  end

  defp workout(%{workout_plan_id: id, workout_video_id: nil}) when is_integer(id), do: {:plan, id}

  defp workout(%{workout_plan_id: nil, workout_video_id: id}) when is_integer(id),
    do: {:video, id}
end
