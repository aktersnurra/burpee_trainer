defmodule BurpeeTrainerWeb.FmtTest do
  use ExUnit.Case, async: true
  alias BurpeeTrainerWeb.Fmt

  test "a goal reads the same wherever it is shown" do
    goal = %{
      burpee_type: :navy_seal,
      burpee_count_target: 60,
      duration_sec_target: 1200,
      date_target: ~D[2026-12-01]
    }

    assert Fmt.goal(goal, ~D[2026-10-12]) == "60 Navy SEAL burpees in 20 min by 1 Dec"
    # The year shows only when the day and month could be another year's.
    assert Fmt.goal(goal, ~D[2025-11-01] |> Date.add(100)) =~ ~r/by 1 Dec$/
    assert Fmt.goal(goal, ~D[2025-12-30]) == "60 Navy SEAL burpees in 20 min by 1 Dec 2026"

    assert Fmt.goal(%{goal | burpee_type: :six_count}, ~D[2026-10-12]) ==
             "60 six-count burpees in 20 min by 1 Dec"
  end
end
