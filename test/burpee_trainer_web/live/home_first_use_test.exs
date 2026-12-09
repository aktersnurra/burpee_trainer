defmodule BurpeeTrainerWeb.HomeFirstUseTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts.Scope

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    {:ok, conn: init_test_session(conn, %{user_id: user.id}), user: user}
  end

  test "a fresh user opens on the library: nothing is planned and the workouts are there",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "[data-home-state=library] [data-primary-action=choose]")
    refute has_element?(view, "#home-action")

    view |> element("#home-library") |> render_click()

    assert has_element?(
             view,
             "#home-alternatives-panel:not([hidden]) #home-alternatives",
             "Starter Six-Count"
           )
  end

  test "a stale delete in the normal chooser reports the failure in place", %{
    conn: conn,
    user: user
  } do
    plan = plan_fixture(user, %{target_reps: 10})
    queue_fixture(user)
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

  test "the workout reads as its structure in a sentence", %{conn: conn, user: user} do
    queue_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#home-shape", "sets of")
  end
end
