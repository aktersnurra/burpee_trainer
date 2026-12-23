defmodule BurpeeTrainer.Workouts.ShapeTest do
  use ExUnit.Case, async: true
  use ExUnitProperties
  alias BurpeeTrainer.Workouts.Shape

  defp work(reps, every, move \\ nil),
    do: %{
      "kind" => "work",
      "reps" => reps,
      "sec_per_rep" => every,
      "sec_per_burpee" => move || every
    }

  defp rest(seconds), do: %{"kind" => "rest", "duration_sec" => seconds}

  test "equal sets are one line, the last one with them, and rest is the whole pause" do
    events = [work(3, 8, 5), rest(267), work(3, 8, 5), rest(267), work(3, 8, 5)]

    assert [%{count: 3, reps: 3, every_ms: 8_000, rest_sec: 270}] =
             lines = Shape.lines(%{"events" => events})

    assert Shape.summary(lines) == "3 × 3"
  end

  test "sets that differ keep their own line, in order" do
    lines =
      Shape.lines(%{"events" => [work(10, 4), rest(45), work(5, 5.5), rest(120), work(5, 5)]})

    assert Enum.map(lines, &{&1.count, &1.reps, &1.rest_sec}) == [
             {1, 10, 45},
             {1, 5, 120},
             {1, 5, nil}
           ]

    assert Shape.summary(lines) == "10, 5, 5"
    assert Enum.map(lines, &Shape.every_label/1) == ["4 s", "5.5 s", "5 s"]
  end

  test "a workout that ends on a rest shows it" do
    assert [%{count: 1, reps: 100, rest_sec: 650}] =
             Shape.lines(%{"events" => [work(100, 5.5), rest(650)]})
  end

  property "no set is lost, added or moved, and only different sets start a new line" do
    set = tuple({integer(1..20), member_of([4, 5.5, 12]), member_of([0, 30, 60])})

    check all(sets <- list_of(set, min_length: 1, max_length: 20)) do
      events =
        Enum.flat_map(sets, fn {reps, every, rest} ->
          [work(reps, every) | if(rest > 0, do: [rest(rest)], else: [])]
        end)

      lines = Shape.lines(%{"events" => events})

      assert Enum.flat_map(lines, &List.duplicate(&1.reps, &1.count)) ==
               Enum.map(sets, &elem(&1, 0))

      for [a, b] <- Enum.chunk_every(lines, 2, 1, :discard) do
        refute Map.delete(a, :count) == Map.delete(b, :count)
      end
    end
  end
end
