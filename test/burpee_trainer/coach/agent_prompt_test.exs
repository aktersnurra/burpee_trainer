defmodule BurpeeTrainer.Coach.AgentPromptTest do
  use BurpeeTrainer.DataCase, async: false
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.Coach.AgentPrompt

  test "the context carries the week and only the athlete's history" do
    scope = scope_fixture()
    free_form_session_fixture(scope.user, %{burpee_count_actual: 75, duration_sec_actual: 1200})
    free_form_session_fixture(user_fixture(), %{burpee_count_actual: 300})
    slot = %{completed_sec: 1200, remaining_sec: 3600}

    context = scope |> AgentPrompt.context(slot) |> Jason.encode!() |> Jason.decode!()
    assert context["slot"] == %{"completed_sec" => 1200, "remaining_sec" => 3600}
    assert [%{"reps" => 75, "duration_sec" => 1200}] = context["recent_sessions"]
  end
end
