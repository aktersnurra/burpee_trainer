defmodule BurpeeTrainerWeb.HomeFirstUseTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Repo
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Policy

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    {:ok, conn: init_test_session(conn, %{user_id: user.id}), user: user}
  end

  test "a fresh user opens on a ready starter workout", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "[data-home-state=start] [data-primary-action=start]")
    assert has_element?(view, "#home-action[aria-label='Start workout'] .hero-play-solid")
    assert render(view) =~ "Starter Six-Count"
    refute has_element?(view, "#home-bootstrap-form")
  end

  test "Home shows the planner's reason under the workout", %{conn: conn, user: user} do
    {:ok, slot} = Policy.required_slot(Scope.for_user(user), DateTime.utc_now(:second))
    {:ok, selection} = BurpeeTrainer.Workouts.ensure_home_selection(Scope.for_user(user), slot)

    Repo.update_all(
      from(r in BurpeeTrainer.Workouts.CoachRecommendation,
        where: r.id == ^selection.recommendation_id
      ),
      set: [rationale: "An easy twenty minutes to find your rhythm."]
    )

    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#home-planner-rationale", "An easy twenty minutes")
  end

  test "a stale delete in the normal chooser reports the failure in place", %{
    conn: conn,
    user: user
  } do
    plan = plan_fixture(user, %{target_reps: 10})
    {:ok, view, _} = live(conn, ~p"/")
    view |> element("#home-summary") |> render_click()
    render_click(view, "open_chooser", %{})
    {:ok, _} = BurpeeTrainer.Workouts.archive_plan(Scope.for_user(user), plan.id)

    view |> element("#home-delete-workout-#{plan.id}") |> render_click()
    # Arming reads the list again, so the stale row is gone; a tap already sent still fails.
    refute has_element?(view, "#home-delete-workout-#{plan.id}")
    render_click(view, "delete_workout", %{"id" => to_string(plan.id)})

    assert has_element?(
             view,
             "#home-alternatives-panel:not([hidden]) #home-chooser-error[role=alert]"
           )

    assert_push_event(view, "home_chooser_rejected", %{})
    assert has_element?(view, "#home-action")
  end

  test "the workout reads as its structure in a sentence", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#home-shape", "sets of")
  end
end
