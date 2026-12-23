defmodule BurpeeTrainer.WeekWindowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BurpeeTrainer.WeekWindow

  defp session(type, sec, minutes_in, tags \\ nil),
    do: %{
      burpee_type: type,
      duration_sec_actual: sec,
      tags: tags,
      completed_at: DateTime.add(~U[2026-10-12 06:00:00Z], minutes_in * 60, :second)
    }

  test "the week's sessions in the order they were done; warmups do not count" do
    week = [
      session(:six_count, 1_200, 60),
      session(:navy_seal, 300, 5, "warmup"),
      session(:navy_seal, 2_400, 0)
    ]

    assert WeekWindow.lay_out(week) |> Enum.map(&{&1.status, &1.burpee_type, &1.duration_sec}) ==
             [{:done, :navy_seal, 2_400}, {:done, :six_count, 1_200}]
  end

  property "the week's days hold what was done and what is planned in it, and nothing else" do
    start = ~D[2026-12-21]
    date = map(integer(-3..10), &Date.add(start, &1))

    check all(done <- list_of(date), planned <- list_of(tuple({date, integer(1..2_400)}))) do
      days = WeekWindow.days(start, done, planned)
      dates = Enum.map(days, & &1.date)
      assert dates == Enum.map(0..6, &Date.add(start, &1))

      assert days |> Enum.filter(& &1.done?) |> MapSet.new(& &1.date) ==
               done |> Enum.filter(&(&1 in dates)) |> MapSet.new()

      assert Enum.sum_by(days, & &1.planned_sec) ==
               Enum.sum(for {date, seconds} <- planned, date in dates, do: seconds)
    end
  end
end
