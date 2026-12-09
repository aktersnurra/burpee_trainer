defmodule BurpeeTrainer.Mcp.Tools.ShowWorkout do
  @moduledoc """
  MCP tool: shows a queued workout to the athlete as a card in the chat. Reading and
  planning tools draw nothing, so the model reads as often as it needs and shows once.
  """
  @behaviour BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Coach.{Rationale, Tool, Voice}
  alias BurpeeTrainer.Mcp.{WorkoutCard, WorkoutCardView}

  @max_suggestions 2
  @max_suggestion_length 32

  def name, do: "show_workout"

  def description,
    do:
      "Show a queued workout to the athlete as a card: the result is drawn for them " <>
        "(name, reps, the path toward their goal, every set and a start button), so do " <>
        "not repeat it in text; add one sentence of why at most. Give the queue item id, " <>
        "why (one plain sentence on the workout as a whole, read beside your suggestions) " <>
        "and up to two suggestions: changes you expect them to want, from their past " <>
        "sessions, each a few words they could say to you (\"Hold at 40\", \"More rest " <>
        "before set 7\"). A tap sends the suggestion to you as their message; change the " <>
        "workout with queue_workout and skip_queue_item, then show the new item: with " <>
        "the open card's own update_card when you are offered it, so the card they are " <>
        "looking at changes, and with show_workout otherwise. For the " <>
        "sets worth a second look, give sets: the set's number, why, and up to two " <>
        "suggestions that name the set (\"Set 4: back to 5\"). The card starts with the " <>
        "camera and the warm-up as the athlete last had them; give camera or warmup only " <>
        "when they say how they want this one (\"with the camera\", \"skip the " <>
        "warm-up\"). The same data comes back " <>
        "to you: previous is their last session of this type and length, was each set's " <>
        "reps then, path the reps per session toward the goal."

  def meta, do: %{"ui" => %{"resourceUri" => WorkoutCardView.uri()}}

  def schema do
    suggestions = %{
      "type" => "array",
      "maxItems" => @max_suggestions,
      "items" => %{"type" => "string", "maxLength" => @max_suggestion_length}
    }

    why = %{
      "type" => "string",
      "maxLength" => Rationale.max_length(),
      "description" => "One plain sentence from their past sessions. No internal terms or ids."
    }

    Tool.object(
      %{
        "id" => %{"type" => "integer", "minimum" => 1, "description" => "The queue item."},
        "why" => why,
        "suggestions" => suggestions,
        "camera" => %{
          "type" => "boolean",
          "description" => "Count reps with the camera. Only when the athlete says."
        },
        "warmup" => %{
          "type" => "boolean",
          "description" => "Start with the warm-up. Only when the athlete says."
        },
        "sets" => %{
          "type" => "array",
          "items" =>
            Tool.object(
              %{
                "set" => %{"type" => "integer", "minimum" => 1},
                "why" => why,
                "suggestions" => suggestions
              },
              ["set", "why"]
            )
        }
      },
      ["id", "why"]
    )
  end

  def call(scope, %{"id" => id, "why" => why} = args, _) when is_integer(id) do
    with [] <- Map.keys(args) -- ~w[id why suggestions sets camera warmup],
         {:ok, said} <- start_choices(Map.take(args, ~w[camera warmup])),
         {:ok, why} <- sentence(why),
         {:ok, suggestions} <- suggestions(Map.get(args, "suggestions", [])),
         {:ok, payload} <- WorkoutCard.payload(scope, id, DateTime.utc_now(:second), base_url()),
         {:ok, sets} <- sets(Map.get(args, "sets", []), length(payload["workout"]["sets"])) do
      {:ok,
       payload
       |> Map.update!("start", &Map.merge(&1, said))
       |> Map.put("coach", %{"why" => why, "suggestions" => suggestions, "sets" => sets})}
    else
      [_ | _] = unknown -> {:error, "unknown fields: #{Enum.join(unknown, ", ")}"}
      {:error, message} -> {:error, message <> "; nothing was shown"}
    end
  end

  def call(_, _, _), do: {:error, "show_workout takes a queue item id and why"}

  @doc false
  def base_url, do: BurpeeTrainerWeb.Endpoint.url()

  # What the athlete said about this start; the account's own choices fill in the rest.
  defp start_choices(said) do
    if Enum.all?(said, fn {_choice, value} -> is_boolean(value) end),
      do: {:ok, said},
      else: {:error, "camera and warmup are true or false"}
  end

  defp sentence(text) do
    with {:error, message} <- Rationale.validate(text),
         do: {:error, String.replace(message, "rationale", "why")}
  end

  defp suggestions(list) when is_list(list) and length(list) <= @max_suggestions do
    list
    |> Enum.reduce_while({:ok, []}, fn suggestion, {:ok, done} ->
      case suggestion(suggestion) do
        {:ok, text} -> {:cont, {:ok, [text | done]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, done} -> {:ok, Enum.reverse(done)}
      error -> error
    end)
  end

  defp suggestions(_), do: {:error, "suggestions is a list of at most #{@max_suggestions}"}

  defp suggestion(text) when is_binary(text) do
    trimmed = String.trim(text)

    cond do
      trimmed == "" ->
        {:error, "a suggestion is a few plain words"}

      String.length(trimmed) > @max_suggestion_length ->
        {:error, "a suggestion is at most #{@max_suggestion_length} characters"}

      id = Voice.internal_id(trimmed) ->
        {:error, "a suggestion must not contain internal ids such as #{id}"}

      true ->
        {:ok, trimmed}
    end
  end

  defp suggestion(_), do: {:error, "a suggestion is a string"}

  defp sets(list, count) when is_list(list) do
    list
    |> Enum.reduce_while({:ok, []}, fn entry, {:ok, done} ->
      case set(entry, count, done) do
        {:ok, set} -> {:cont, {:ok, [set | done]}}
        {:error, _} = error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, done} -> {:ok, Enum.sort_by(done, & &1["set"])}
      error -> error
    end)
  end

  defp sets(_, _count), do: {:error, "sets is a list"}

  defp set(%{"set" => number, "why" => why} = entry, count, done)
       when is_integer(number) and number in 1..count//1 do
    with [] <- Map.keys(entry) -- ~w[set why suggestions],
         false <- Enum.any?(done, &(&1["set"] == number)),
         {:ok, why} <- sentence(why),
         {:ok, suggestions} <- suggestions(Map.get(entry, "suggestions", [])) do
      {:ok, %{"set" => number, "why" => why, "suggestions" => suggestions}}
    else
      [_ | _] = unknown -> {:error, "unknown fields in a set: #{Enum.join(unknown, ", ")}"}
      true -> {:error, "set #{number} is given twice"}
      {:error, _} = error -> error
    end
  end

  defp set(_entry, count, _done),
    do: {:error, "each of sets needs a set number from 1 to #{count} and why"}
end

defmodule BurpeeTrainer.Mcp.Tools.GetWorkoutCard do
  @moduledoc """
  MCP tool the card itself calls when it is drawn again, so an old card in the chat shows
  what became of its item. The model is not offered it.
  """
  @behaviour BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Mcp.Tools.ShowWorkout
  alias BurpeeTrainer.Mcp.WorkoutCard

  def name, do: "get_workout_card"

  def description,
    do: "The workout card's data for a queue item as it stands now. Called by the card."

  def meta, do: %{"ui" => %{"visibility" => ["app"]}}

  def schema, do: Tool.object(%{"id" => %{"type" => "integer", "minimum" => 1}}, ["id"])

  def call(scope, %{"id" => id} = args, _) when is_integer(id) and map_size(args) == 1,
    do: WorkoutCard.payload(scope, id, DateTime.utc_now(:second), ShowWorkout.base_url())

  def call(_, _, _), do: {:error, "get_workout_card takes a queue item id"}
end

defmodule BurpeeTrainer.Mcp.Tools.ShowWeek do
  @moduledoc """
  MCP tool: shows the athlete's week as a card in the chat. The card calls it again when it
  is drawn again, so an old card shows the week as it stands.
  """
  @behaviour BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Coach.Tool
  alias BurpeeTrainer.Mcp.Tools.ShowWorkout
  alias BurpeeTrainer.Mcp.{WeekCard, WeekCardView}

  def name, do: "show_week"

  def description,
    do:
      "Show the athlete their week as a card: minutes done against the target, each " <>
        "session done and each workout queued for the rest of the week, the streak of " <>
        "weeks at target, and the path of the next queued workout toward its goal. The " <>
        "result is drawn for them, so do not repeat it in text; add one sentence at " <>
        "most. Use it when they ask how the week is going. The same data comes back to " <>
        "you: sessions are the done ones, then the queued ones, and next is the next " <>
        "queued workout as show_workout returns it."

  def meta, do: %{"ui" => %{"resourceUri" => WeekCardView.uri()}}

  def schema, do: Tool.object(%{}, [])

  def call(scope, args, _) when is_map(args) and map_size(args) == 0,
    do: WeekCard.payload(scope, DateTime.utc_now(:second), ShowWorkout.base_url())

  def call(_, _, _), do: {:error, "show_week takes no arguments"}
end
