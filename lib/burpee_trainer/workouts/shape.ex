defmodule BurpeeTrainer.Workouts.Shape do
  @moduledoc """
  Pure: a workout's structure as the athlete reads it, one line for each kind of set, in order:
  how many, of how many reps, how often a rep starts and the rest after each. Sets that follow
  each other and are the same share a line; the workout's last set joins them although nothing
  rests after it. Rest is the whole pause between two sets: the tail of the last rep's beat and
  any rest after it.
  """

  @type line :: %{
          count: pos_integer(),
          reps: pos_integer(),
          every_ms: pos_integer(),
          rest_sec: non_neg_integer() | nil
        }

  @doc "The lines of a definition's sets. `rest_sec` is nil for a line only the end follows."
  @spec lines(map()) :: [line()]
  def lines(%{"events" => events}) when is_list(events) do
    events
    |> sets()
    |> Enum.reduce([], fn
      %{reps: reps, every_ms: every, rest_sec: rest},
      [%{reps: reps, every_ms: every} = line | lines]
      when rest == line.rest_sec or is_nil(rest) ->
        [%{line | count: line.count + 1} | lines]

      set, lines ->
        [Map.put(set, :count, 1) | lines]
    end)
    |> Enum.reverse()
  end

  def lines(_definition), do: []

  @doc "The sets in a few words: `9 × 15`, or `19, 18, 17` for sets that differ."
  @spec summary([line()]) :: String.t()
  def summary(lines), do: Enum.map_join(lines, ", ", &sets_label/1)

  @doc "A line's sets: `9 × 15`, or `19` for one set."
  @spec sets_label(line()) :: String.t()
  def sets_label(%{count: 1, reps: reps}), do: "#{reps}"
  def sets_label(%{count: count, reps: reps}), do: "#{count} × #{reps}"

  @doc "How often a rep starts, as it is felt: to a tenth under ten seconds, else to the second."
  @spec every_label(line()) :: String.t()
  def every_label(%{every_ms: ms}) when rem(ms, 1_000) == 0, do: "#{div(ms, 1_000)} s"
  def every_label(%{every_ms: ms}), do: "#{:erlang.float_to_binary(ms / 1_000, [:short])} s"

  # Each set with the pause that follows it; the last has none unless the workout ends on a rest.
  defp sets(events) do
    trailing? = match?(%{"kind" => "rest"}, List.last(events))

    sets =
      events
      |> Enum.drop_while(&(&1["kind"] != "work"))
      |> Enum.reduce([], fn
        %{"kind" => "work"} = work, sets ->
          [%{reps: work["reps"], every_ms: beat(work["sec_per_rep"]), rest: tail(work)} | sets]

        %{"kind" => "rest", "duration_sec" => seconds}, [set | sets] ->
          [%{set | rest: set.rest + seconds} | sets]
      end)

    case sets do
      [last | earlier] when not trailing? -> [%{last | rest: nil} | earlier]
      sets -> sets
    end
    |> Enum.reverse()
    |> Enum.map(
      &%{reps: &1.reps, every_ms: &1.every_ms, rest_sec: if(&1.rest, do: round(&1.rest))}
    )
  end

  defp tail(work), do: work["sec_per_rep"] - work["sec_per_burpee"]

  defp beat(seconds) when seconds < 10, do: round(seconds * 10) * 100
  defp beat(seconds), do: round(seconds) * 1_000

  @doc "Seconds as a clock, so rests line up: `0:45`, `4:30`."
  @spec clock(non_neg_integer()) :: String.t()
  def clock(seconds),
    do: "#{div(seconds, 60)}:#{String.pad_leading(Integer.to_string(rem(seconds, 60)), 2, "0")}"
end
