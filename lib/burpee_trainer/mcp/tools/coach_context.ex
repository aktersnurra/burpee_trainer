defmodule BurpeeTrainer.Mcp.Tools.CoachContext do
  @behaviour BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Coach.{AgentPrompt, Memory, Policy, Tool}

  def name, do: "get_coach_context"

  def description,
    do:
      "What to read before you answer: your memory of the athlete (two bounded parts), " <>
        "goals, current level, " <>
        "the reps each level needs in 20 minutes, recent sessions with feedback, and the " <>
        "next session this week. Read it first."

  def schema, do: Tool.object(%{}, [])

  def call(scope, args, _) when is_map(args) and map_size(args) == 0 do
    slot =
      case Policy.required_slot(scope, DateTime.utc_now(:second)) do
        {:ok, slot} -> slot
        _ -> nil
      end

    context = scope |> AgentPrompt.context(slot) |> Jason.encode!() |> Jason.decode!()
    {:ok, Map.put(context, "memory", Memory.snapshot(scope))}
  end

  def call(_, _, _), do: {:error, "get_coach_context takes no arguments"}
end
