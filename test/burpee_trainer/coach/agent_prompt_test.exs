defmodule BurpeeTrainer.Coach.AgentPromptTest do
  use BurpeeTrainer.DataCase, async: false
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.Coach.AgentPrompt

  test "the context carries the supplied slot and only the athlete's history" do
    scope = scope_fixture()
    free_form_session_fixture(scope.user, %{burpee_count_actual: 75, duration_sec_actual: 1200})
    free_form_session_fixture(user_fixture(), %{burpee_count_actual: 300})
    slot = %{burpee_type: :navy_seal, duration_sec: 2400}

    context = scope |> AgentPrompt.context(slot) |> Jason.encode!() |> Jason.decode!()
    assert context["slot"] == %{"burpee_type" => "navy_seal", "duration_sec" => 2400}
    assert [%{"reps" => 75, "duration_sec" => 1200}] = context["recent_sessions"]
  end

  test "a longer slot comes with its reps already counted for the fatigue" do
    scope = scope_fixture()

    free_form_session_fixture(scope.user, %{
      burpee_type: "navy_seal",
      burpee_count_actual: 70,
      duration_sec_actual: 1200
    })

    slot = %{burpee_type: :navy_seal, duration_sec: 2400}
    context = scope |> AgentPrompt.context(slot) |> Jason.encode!() |> Jason.decode!()

    # Repeat 70 per twenty minutes: forty minutes is 105 at most, not 140.
    assert %{"max_reps_per_20" => 70, "slot_reps" => %{"max" => 105}} = context["progression"]
  end
end
