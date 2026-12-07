defmodule BurpeeTrainer.Mcp.Tools.GetQueue do
  @moduledoc "MCP tool: the queue as the agent reads it, every status included."
  @behaviour BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Mcp.Workouts, as: McpWorkouts
  alias BurpeeTrainer.Queue
  alias BurpeeTrainer.Repo
  alias BurpeeTrainer.UserTime
  alias BurpeeTrainer.Workouts
  alias BurpeeTrainer.Workouts.WorkoutVideo

  def name, do: "get_queue"

  def description,
    do:
      "The athlete's queue of dated workouts from a day on (today when from is left out): " <>
        "each with its id, date, workout, who queued it (source coach or manual, and the " <>
        "agent), the reason, and its status: planned, done (with session_id), undone (the " <>
        "athlete took it off; do not queue the same workout for that day again) or skipped. " <>
        "Home shows the first planned item dated today or later."

  def schema,
    do: Tool.object(%{"from" => %{"type" => "string", "description" => "ISO date"}}, [])

  def call(%{user: user} = scope, args, _) when is_map(args) and map_size(args) <= 1 do
    with {:ok, from} <- from(args, user) do
      {:ok, %{"items" => scope |> Queue.items_from(from) |> Enum.map(&encode(scope, &1))}}
    end
  end

  def call(_, _, _), do: {:error, "get_queue takes an optional from date"}

  defp from(%{"from" => iso}, _user) when is_binary(iso) do
    case Date.from_iso8601(iso) do
      {:ok, date} -> {:ok, date}
      {:error, _} -> {:error, "from must be an ISO date such as 2026-12-07"}
    end
  end

  defp from(args, user) when map_size(args) == 0 do
    case UserTime.context(user, DateTime.utc_now(:second)) do
      {:ok, context} -> {:ok, context.date}
      {:error, _} -> {:error, "the athlete's timezone is not known"}
    end
  end

  defp from(_args, _user), do: {:error, "get_queue takes an optional from date"}

  @doc false
  def encode(scope, item) do
    {source, agent} =
      case item.source do
        :manual -> {"manual", nil}
        {:coach, agent} -> {"coach", agent}
      end

    {status, session_id} =
      case item.status do
        {:done, session_id} -> {"done", session_id}
        status -> {to_string(status), nil}
      end

    %{
      "id" => item.id,
      "date" => Date.to_iso8601(item.scheduled_on),
      "workout" => workout(scope, item.workout),
      "source" => source,
      "agent" => agent,
      "reason" => item.reason,
      "status" => status,
      "session_id" => session_id
    }
  end

  defp workout(scope, {:plan, id}) do
    case Workouts.get_library_plan(scope, id) do
      {:ok, plan} -> McpWorkouts.entry(plan)
      {:error, _} -> %{"id" => id, "archived" => true}
    end
  end

  defp workout(_scope, {:video, id}) do
    case Repo.get(WorkoutVideo, id) do
      %WorkoutVideo{} = video -> %{"video_id" => id, "name" => video.name}
      nil -> %{"video_id" => id}
    end
  end
end

defmodule BurpeeTrainer.Mcp.Tools.QueueWorkout do
  @moduledoc "MCP tool: the agent queues one dated workout with its reason."
  @behaviour BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Coach.{Rationale, Tool}
  alias BurpeeTrainer.Home
  alias BurpeeTrainer.Mcp.Tools.GetQueue
  alias BurpeeTrainer.Mcp.Workouts, as: McpWorkouts
  alias BurpeeTrainer.Queue
  alias BurpeeTrainer.Queue.{Draft, Error}
  alias BurpeeTrainer.Workouts

  # Until the app reads its OAuth grants, the one agent that connects is Claude.
  @agent "Claude"

  def name, do: "queue_workout"

  def description,
    do:
      "Queue a workout for a day; Home shows it with your name and your one-sentence " <>
        "reason, and the athlete can undo it in one tap. Give a workout_id from the " <>
        "library, or a new workout in create_workout's form. Read get_queue first and do " <>
        "not queue again what the athlete undid for that day."

  def schema,
    do:
      Tool.object(
        %{
          "date" => %{"type" => "string", "description" => "ISO date the workout is for"},
          "workout_id" => %{"type" => "integer", "minimum" => 1},
          "workout" => %{
            "type" => "object",
            "description" => "A new workout, as create_workout takes it.",
            "properties" => McpWorkouts.schema(),
            "required" => McpWorkouts.required()
          },
          "reason" => %{
            "type" => "string",
            "maxLength" => Rationale.max_length(),
            "description" => Rationale.description()
          }
        },
        ["date", "reason"]
      )

  def call(scope, %{"date" => date, "reason" => reason} = args, _) when map_size(args) == 3 do
    with {:ok, date} <- date(date),
         {:ok, _} <- Rationale.validate(reason),
         {:ok, plan_id} <- plan_id(scope, args),
         {:ok, draft} <- Draft.coach({:plan, plan_id}, date, @agent, reason),
         {:ok, item} <- Queue.schedule(scope, draft) do
      Home.broadcast_changed(scope)
      {:ok, %{"item" => GetQueue.encode(scope, item)}}
    else
      {:error, %Error{code: :reason_invalid, context: %{message: message}}} ->
        {:error, message}

      {:error, %Error{}} ->
        {:error, "that workout is not in the athlete's library; nothing was queued"}

      {:error, message} when is_binary(message) ->
        {:error, message}

      {:error, _} ->
        {:error, "the workout could not be queued; nothing changed"}
    end
  end

  def call(_, _, _),
    do: {:error, "queue_workout takes a date, a reason and either workout_id or workout"}

  defp date(iso) when is_binary(iso) do
    case Date.from_iso8601(iso) do
      {:ok, date} -> {:ok, date}
      {:error, _} -> {:error, "date must be an ISO date such as 2026-12-07"}
    end
  end

  defp date(_), do: {:error, "date must be an ISO date such as 2026-12-07"}

  defp plan_id(scope, %{"workout_id" => id}) when is_integer(id) do
    case Workouts.get_library_plan(scope, id) do
      {:ok, plan} -> {:ok, plan.id}
      {:error, _} -> {:error, "no workout #{id} in the athlete's library"}
    end
  end

  defp plan_id(scope, %{"workout" => workout}) when is_map(workout) do
    with {:ok, definition} <- McpWorkouts.definition(workout),
         {:ok, plan} <-
           Workouts.commit_approved_workout(scope, definition, "Made with Claude",
             approval_key: Ecto.UUID.generate()
           ) do
      {:ok, plan.id}
    end
  end

  defp plan_id(_scope, _args), do: {:error, "give workout_id or workout"}
end
