defmodule BurpeeTrainer.WeekWindowTest do
  use ExUnit.Case, async: true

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
end
