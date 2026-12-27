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
            "reason" => reason,
            "review" => "The rests may be short."
          }
        }
      })

    refute result["isError"]
  end

  test "an empty queue is an unplanned week; what Claude queues shows on an open Home with its reason, and the coach is asked about it",
       %{conn: conn, scope: scope, plan: plan, today: today} do
    {:ok, home, _} = live(conn, ~p"/")
    # Nothing planned: play opens the library, which opens in the drawer.
    assert has_element?(home, "#home-page[data-home-state=unplanned]")
    home |> element("#home-choose") |> render_click()
    assert has_element?(home, "#home-alternatives-panel:not([hidden]) #home-alternatives")

    assert has_element?(home, "#home-alternative-plan-#{plan.id}-select")
    refute has_element?(home, "#home-action")

    queue_over_mcp(scope, plan, today, "Shorter sets after a tough week.")

    assert has_element?(home, "#home-page[data-home-state=planned] #home-workout-name", plan.name)
    assert has_element?(home, "#home-queue-agent", "Claude")
    assert has_element?(home, "#home-queue-reason", "Shorter sets after a tough week.")
    assert has_element?(home, "#home-next-day", "Today")

    assert has_element?(
             home,
             ~s(#nav-coach[href^="https://claude.ai/new?q=Edit+the+burpee+workout+queued+for+today"])
           )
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

    queue_over_mcp(scope, plan, Date.add(today, 1), "An easy one to follow.")

    {:ok, home, _} = live(conn, ~p"/")

    assert has_element?(home, "#home-done-today h1", "Done for today")

    assert has_element?(
             home,
             ~s(#nav-coach[href*="session+#{session.id}"]),
             "How today went"
           )

    assert has_element?(home, "#home-done-next", "Next is #{plan.name} tomorrow")
    refute has_element?(home, "#home-action")
  end

  test "a trained day names the next later day's workout even while one is still planned for today",
       %{conn: conn, scope: scope, plan: plan, today: today} do
    queue_over_mcp(scope, plan, today, "Shorter sets after a tough week.")
    {:ok, home, _} = live(conn, ~p"/")
    home |> element("#home-action") |> render_click()
    session = Workouts.current_started_session(scope)

    {:ok, _} =
      Workouts.complete_session(
        scope,
        session.id,
        %{"burpee_count_actual" => 30, "duration_sec_actual" => 1200},
        :timed
      )

    queue_over_mcp(scope, plan, today, "A second one, if you want it.")
    queue_over_mcp(scope, plan, Date.add(today, 1), "An easy one to follow.")

    {:ok, home, _} = live(conn, ~p"/")

    assert has_element?(home, "#home-done-next", "tomorrow")
  end

  test "the agent's links open the runner: today's item, an item by id, and a session in progress",
       %{conn: conn, scope: scope, plan: plan, today: today} do
    # Nothing planned for today: the link opens Home.
    assert redirected_to(get(conn, ~p"/w/today")) == ~p"/"

    queue_over_mcp(scope, plan, Date.add(today, 1), "Tomorrow's.")
    [tomorrow] = Queue.planned_from(scope, today)
    assert redirected_to(get(conn, ~p"/w/today")) == ~p"/"

    queue_over_mcp(scope, plan, today, "Today's.")
    opened = redirected_to(get(conn, ~p"/w/today"))
    session = Workouts.current_started_session(scope)
    to = ~p"/session/#{session.id}"

    # Opened from a link the runner waits for a tap: nobody pressed play on this page yet.
    assert opened == to <> "?wait=1"
    {:ok, _runner, html} = live(conn, opened)
    assert html =~ ~s(data-wait-for-start="true")
    {:ok, _runner, html} = live(conn, to)
    assert html =~ ~s(data-wait-for-start="false")

    # A session in progress is resumed, not replaced, whichever link is opened.
    assert redirected_to(get(conn, ~p"/w/#{tomorrow.id}")) == opened
    assert redirected_to(get(conn, ~p"/w/today")) == opened
    assert BurpeeTrainer.Repo.aggregate(BurpeeTrainer.Workouts.WorkoutSession, :count) == 1
  end

  test "a link that says how to start sets this device's camera and warm-up, and the account remembers",
       %{conn: conn, scope: scope, plan: plan, today: today} do
    queue_over_mcp(scope, plan, today, "Today's.")
    [item] = Queue.planned_from(scope, today)

    started = get(conn, ~p"/w/#{item.id}?camera=1&warmup=0")
    assert redirected_to(started) =~ "/session/"

    # The runner reads the two cookies in the browser, as Home's toggles write them.
    assert %{value: "1", http_only: false} = started.resp_cookies["burpee_start_camera"]
    assert %{value: "0", http_only: false} = started.resp_cookies["burpee_start_warmup"]
    assert BurpeeTrainer.Accounts.start_choices(scope) == %{"camera" => true, "warmup" => false}

    # A link that does not say, or says something else, changes neither.
    for path <- [~p"/w/#{item.id}", ~p"/w/#{item.id}?camera=yes&warmup=0", ~p"/w/today?camera=0"] do
      opened = get(conn, path)
      assert redirected_to(opened) =~ "/session/"
      refute Enum.any?(Map.keys(opened.resp_cookies), &String.starts_with?(&1, "burpee_start_"))
    end

    assert BurpeeTrainer.Accounts.start_choices(scope) == %{"camera" => true, "warmup" => false}
  end

  test "a link to another user's item, or to nothing, opens Home and starts nothing", %{
    conn: conn,
    scope: scope
  } do
    other = scope_fixture()
    theirs = queue_fixture(other.user, plan_fixture(other.user))

    for path <- [~p"/w/#{theirs.id}", ~p"/w/not-a-number", ~p"/w/999999"] do
      assert redirected_to(get(conn, path)) == ~p"/"
    end

    assert Workouts.current_started_session(scope) == nil
    assert Workouts.current_started_session(other) == nil
  end

  test "Claude reads a missed workout on the day it moved to", %{
    scope: scope,
    plan: plan,
    today: today
  } do
    # Monday has no day before it this week, so a workout missed there cannot be.
    missed_on = Date.beginning_of_week(today)

    if missed_on != today do
      missed = queue_fixture(scope.user, plan, date: missed_on)

      {:reply, %{"result" => %{"structuredContent" => %{"items" => items}}}} =
        Mcp.handle(scope, %{
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "tools/call",
          "params" => %{"name" => "get_queue", "arguments" => %{}}
        })

      assert [%{"id" => id, "date" => date, "status" => "planned"}] = items
      assert id == missed.id
      assert date == Date.to_iso8601(today)
    end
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

    # On a Saturday or Sunday the later day is in next week, and this week has nothing
    # planned: Home asks to plan it first.
    if Date.beginning_of_week(later) == Date.beginning_of_week(today) do
      assert has_element?(home, "#home-next-day", Calendar.strftime(later, "%a %-d %b"))
      assert has_element?(home, "#home-action")
    else
      assert has_element?(home, "#home-unplanned")
      refute has_element?(home, "#home-next-day")
    end
  end
end
