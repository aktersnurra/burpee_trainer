defmodule BurpeeTrainerWeb.Flows.QueueFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Mcp
  alias BurpeeTrainer.Queue
  alias BurpeeTrainer.UserTime
  alias BurpeeTrainer.Workouts

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    {:ok, %{date: today}} = UserTime.context(user, DateTime.utc_now(:second))
    plan = plan_fixture(user, %{target_reps: 30, target_duration_sec: 1200})

    %{
      conn: init_test_session(conn, %{user_id: user.id}),
      scope: Scope.for_user(user),
      plan: plan,
      today: today
    }
  end

  defp queue_over_mcp(scope, plan, date, reason) do
    {:reply, %{"result" => result}} =
      Mcp.handle(scope, %{
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "tools/call",
        "params" => %{
          "name" => "queue_workout",
          "arguments" => %{
            "workout_id" => plan.id,
            "date" => Date.to_iso8601(date),
            "reason" => reason
          }
        }
      })

    refute result["isError"]
  end

  test "an empty queue is the library; what Claude queues shows on an open Home with its reason; Undo takes it off",
       %{conn: conn, scope: scope, plan: plan, today: today} do
    {:ok, home, _} = live(conn, ~p"/")
    assert has_element?(home, "#home-page[data-home-state=library] #home-title-action")
    refute has_element?(home, "#home-action")

    queue_over_mcp(scope, plan, today, "Shorter sets after a tough week.")

    assert has_element?(home, "#home-page[data-home-state=planned] #home-summary", plan.name)
    assert has_element?(home, "#home-queue-agent", "Claude")
    assert has_element?(home, "#home-queue-reason", "Shorter sets after a tough week.")
    assert has_element?(home, "#home-next-day", "Today")
    assert has_element?(home, "#home-undo[aria-label]")

    home |> element("#home-undo") |> render_click()

    assert has_element?(home, "#home-page[data-home-state=library]")
    assert [%{status: :undone}] = Queue.items_from(scope, today)
  end

  test "starting the queued workout and saving it makes the item done and Home points to the coach",
       %{conn: conn, scope: scope, plan: plan, today: today} do
    queue_over_mcp(scope, plan, today, "Shorter sets after a tough week.")
    {:ok, home, _} = live(conn, ~p"/")

    home |> element("#home-action") |> render_click()
    session = Workouts.current_started_session(scope)
    assert_redirect(home, ~p"/session/#{session.id}")

    {:ok, _} =
      Workouts.complete_session(
        scope,
        session.id,
        %{"burpee_count_actual" => 30, "duration_sec_actual" => 1200},
        :timed
      )

    assert [%{status: {:done, done}}] = Queue.items_from(scope, today)
    assert done == session.id

    {:ok, home, _} = live(conn, ~p"/")
    assert has_element?(home, "#home-done-status", "Ask Claude how it went")
    refute has_element?(home, "#home-action")
  end

  test "a workout queued for a later day shows with its day", %{
    conn: conn,
    scope: scope,
    plan: plan,
    today: today
  } do
    later = Date.add(today, 2)
    queue_over_mcp(scope, plan, later, "Two days to recover first.")

    {:ok, home, _} = live(conn, ~p"/")
    assert has_element?(home, "#home-next-day", Calendar.strftime(later, "%a %-d %b"))
    assert has_element?(home, "#home-action")
  end
end
