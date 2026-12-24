defmodule BurpeeTrainerWeb.HomePlanWeekTest do
  @moduledoc "Home asks about the week: to plan it, by hand or with the coach, or to finish it short."
  use BurpeeTrainerWeb.ConnCase, async: false

  import BurpeeTrainer.Fixtures
  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveViewTest

  alias BurpeeTrainer.{Accounts, Queue, Repo, UserTime}
  alias BurpeeTrainer.Accounts.{Scope, User}
  alias BurpeeTrainerWeb.HomeLive

  # A Friday: three days left of its week.
  @friday ~U[2025-09-05 08:00:00Z]

  defp settled_user do
    user = user_fixture()
    {:ok, user} = Accounts.update_timezone(user, "Etc/UTC")
    Repo.update_all(User, set: [inserted_at: ~U[2025-01-01 00:00:00Z]])
    Repo.reload!(user)
  end

  test "planning by hand takes a tap a day, from today on, and ends when the minutes are planned",
       %{conn: conn} do
    user = user_fixture()
    {:ok, user} = Accounts.update_timezone(user, "Etc/UTC")
    {:ok, %{date: today}} = UserTime.context(user, DateTime.utc_now(:second))
    plan = plan_fixture(user, %{target_reps: 30, target_duration_sec: 1200})
    {:ok, home, _} = live(init_test_session(conn, %{user_id: user.id}), ~p"/")

    assert has_element?(home, ~s(#home-plan-with-coach[href^="https://claude.ai/new?q=Plan"]))
    home |> element("#home-plan-by-hand") |> render_click()
    assert has_element?(home, "#home-alternatives-panel:not([hidden]) #home-plan-days")

    # In the sign-up week the target is a session for each day left, four at most.
    days = min(Date.diff(Date.end_of_week(today), today) + 1, 4)

    for offset <- 0..(days - 1) do
      weekday = today |> Date.add(offset) |> Date.day_of_week()
      assert has_element?(home, "#home-plan-day-#{weekday}[aria-pressed=true]")
      home |> element("#home-alternative-plan-#{plan.id}-select") |> render_click()
    end

    refute has_element?(home, "#home-plan-days")
    assert has_element?(home, "#home-alternatives-panel[hidden]")
    assert has_element?(home, "#home-workout-name", plan.name)

    assert Enum.map(Queue.planned_from(Scope.for_user(user), today), & &1.scheduled_on) ==
             Enum.map(0..(days - 1), &Date.add(today, &1))
  end

  test "a tap on a day plans that one: a rest day is passed over, and a planned day gets another workout" do
    user = settled_user()
    first = plan_fixture(user, %{target_duration_sec: 1200})
    second = plan_fixture(user, %{target_duration_sec: 1200})

    socket = user |> mount_home(@friday) |> event("plan_week", %{})
    assert socket.assigns.plan_day == ~D[2025-09-05]

    # Friday off, Saturday planned, then Sunday is next, then Friday, the day left out.
    socket = event(socket, "plan_day", %{"date" => "2025-09-06"})
    socket = plan(socket, first)
    assert socket.assigns.plan_day == ~D[2025-09-07]

    # Back to Saturday for another workout, and a day that is over cannot be planned.
    socket = event(socket, "plan_day", %{"date" => "2025-09-06"})
    socket = event(socket, "plan_day", %{"date" => "2025-09-04"})
    socket = plan(socket, second)
    assert socket.assigns.plan_day == ~D[2025-09-07]

    assert [%{scheduled_on: ~D[2025-09-06], workout: {:plan, planned}}] =
             Queue.planned_from(Scope.for_user(user), ~D[2025-09-01])

    assert planned == second.id
  end

  test "more minutes than the days hold: Home asks, and going on is remembered while the workout stays startable" do
    user = settled_user()
    plan = plan_fixture(user, %{target_duration_sec: 1200})
    queue_fixture(user, plan, date: ~D[2025-09-05])

    socket = mount_home(user, @friday)
    assert present?(socket, "#home-short-week #home-replan[href^='https://claude.ai/new?q=']")
    assert present?(socket, "#home-action")

    socket = event(socket, "accept_short_week", %{})
    {:noreply, socket} = HomeLive.handle_info(:home_changed, socket)
    refute present?(socket, "#home-short-week")
    assert present?(socket, "#home-action")

    refute present?(mount_home(user, @friday), "#home-short-week")
  end

  test "a trained day with nothing planned after it asks for the rest of the week" do
    user = settled_user()

    free_form_session_fixture(user, %{
      completed_at: @friday,
      duration_sec_actual: 2400,
      burpee_count_actual: 100
    })

    socket = mount_home(user, DateTime.add(@friday, 1, :hour))
    assert present?(socket, "[data-home-state=done_today] #home-plan-by-hand")
    refute present?(socket, "#home-short-week")

    # Planned from tomorrow on: today is done.
    assert event(socket, "plan_week", %{}).assigns.plan_day == ~D[2025-09-06]
  end

  defp plan(socket, plan),
    do: event(socket, "plan_workout", %{"id" => to_string(plan.id), "kind" => "plan"})

  defp event(socket, name, params) do
    {:noreply, socket} = HomeLive.handle_event(name, params, socket)
    socket
  end

  defp mount_home(user, now) do
    socket = %Phoenix.LiveView.Socket{
      endpoint: BurpeeTrainerWeb.Endpoint,
      private: %{lifecycle: %Phoenix.LiveView.Lifecycle{}, live_temp: %{}},
      assigns: %{
        __changed__: %{},
        current_scope: Scope.for_user(user),
        current_level: :level_1a,
        flash: %{}
      }
    }

    {:ok, socket} = HomeLive.mount(%{}, %{}, assign(socket, home_now: fn -> now end))
    socket
  end

  defp present?(socket, selector) do
    render_component(&HomeLive.render/1, socket.assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.any?()
  end
end
