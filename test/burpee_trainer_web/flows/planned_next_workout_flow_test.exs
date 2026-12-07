defmodule BurpeeTrainerWeb.Flows.PlannedNextWorkoutFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.{Mcp, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Policy

  test "a workout Claude plans shows on an open Home with its reason", %{conn: conn} do
    user = user_fixture()
    scope = Scope.for_user(user)
    {:ok, slot} = Policy.required_slot(scope, DateTime.utc_now(:second))

    plan =
      plan_fixture(user, %{
        burpee_type: to_string(slot.burpee_type),
        target_reps: 30,
        target_duration_sec: slot.duration_sec
      })

    {:ok, before} = Workouts.ensure_home_selection(scope, slot)
    {:ok, home, _} = live(init_test_session(conn, %{user_id: user.id}), ~p"/")
    assert has_element?(home, "#home-summary", before.plan.name)

    {:reply, %{"result" => result}} =
      Mcp.handle(scope, %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/call",
        "params" => %{
          "name" => "plan_next_workout",
          "arguments" => %{
            "workout_id" => plan.id,
            "rationale" => "Shorter sets after a tough week."
          }
        }
      })

    refute result["isError"]
    assert has_element?(home, "#home-summary", plan.name)
    assert has_element?(home, "#home-planner-rationale", "Shorter sets after a tough week.")
    assert has_element?(home, "#home-action")
  end
end
