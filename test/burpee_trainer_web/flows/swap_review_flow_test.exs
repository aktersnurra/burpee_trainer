defmodule BurpeeTrainerWeb.Flows.SwapReviewFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.{Queue, Repo}
  alias BurpeeTrainer.Workouts.WorkoutSession

  test "a tap on another workout makes it today's, ahead of the coach's, without starting it",
       %{conn: conn} do
    scope = scope_fixture()
    coach = queue_fixture(scope.user)
    plan = plan_fixture(scope.user, %{target_reps: 40, target_duration_sec: 1200})
    {:ok, view, _} = live(init_test_session(conn, %{user_id: scope.user.id}), ~p"/")
    view |> element("#home-summary") |> render_click()
    render_click(view, "open_chooser", %{})

    view |> element("#home-alternative-plan-#{plan.id}-select") |> render_click()

    assert has_element?(view, "#home-workout-name", plan.name)
    refute has_element?(view, "#home-queue-reason")
    assert has_element?(view, "#home-alternatives-panel[hidden]")
    assert Repo.aggregate(WorkoutSession, :count) == 0

    assert [%{source: :manual, workout: {:plan, picked}}, ^coach] =
             Queue.planned_from(scope, coach.scheduled_on)

    assert picked == plan.id
  end
end
