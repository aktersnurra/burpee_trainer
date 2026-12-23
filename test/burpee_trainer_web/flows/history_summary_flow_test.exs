defmodule BurpeeTrainerWeb.Flows.HistorySummaryFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Summary

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    %{conn: init_test_session(conn, %{user_id: user.id}), user: user}
  end

  test "the coach's look back heads Progress, and its note stands in when there is none", %{
    conn: conn,
    user: user
  } do
    goal_fixture(user, %{burpee_count_target: 150})
    free_form_session_fixture(user, %{duration_sec_actual: 1_500})
    summary_fixture(user, "Best so far 25 of 150 reps.", "Six-count held at 25 reps.")

    {:ok, view, _} = live(conn, ~p"/progress")
    assert has_element?(view, "#home-week-duration", "25 of 80 min")
    # Each type's goal reads in its own gauge.
    assert has_element?(view, "#progress-gauge-six_count[data-kind=goal]", "of 150 by")
    assert has_element?(view, "#progress-gauge-navy_seal[data-kind=none]", "No sessions yet")
    assert has_element?(view, "#history-coach-summary", "Six-count held")
    refute has_element?(view, "#history-coach-summary", "Best so far")

    summary_fixture(user, "Best so far 25 of 150 reps.")
    {:ok, view, _} = live(conn, ~p"/progress")
    assert has_element?(view, "#history-coach-summary", "Best so far")
  end

  test "each burpee type has its own gauge, and both share one chart", %{
    conn: conn,
    user: user
  } do
    goal_fixture(user, %{burpee_count_target: 150})

    goal_fixture(user, %{
      burpee_type: "navy_seal",
      burpee_count_target: 60,
      date_target: Date.to_iso8601(Date.add(Date.utc_today(), 89))
    })

    free_form_session_fixture(user, %{duration_sec_actual: 1_200, burpee_count_actual: 140})
    # Longer than 20 minutes, so it does not count toward the goal.
    free_form_session_fixture(user, %{duration_sec_actual: 1_500, burpee_count_actual: 149})

    free_form_session_fixture(user, %{
      burpee_type: "navy_seal",
      duration_sec_actual: 1_200,
      burpee_count_actual: 30
    })

    {:ok, view, _} = live(conn, ~p"/progress")
    assert has_element?(view, "#progress-gauge-six_count .progress-gauge-number", "140")
    assert has_element?(view, "#progress-gauge-navy_seal .progress-gauge-number", "30")
    assert has_element?(view, "#progress-gauge-navy_seal", "of 60 by")
    # One chart, each type on its own axis topped by its goal.
    assert has_element?(view, "#home-history-trend-axis-six-count", "150")
    assert has_element?(view, "#home-history-trend-axis-navy-seal", "60")
  end

  test "with no goal, the best shows, not the latest, against the next level", %{
    conn: conn,
    user: user
  } do
    for reps <- [110, 130, 120],
        do:
          free_form_session_fixture(user, %{duration_sec_actual: 1_200, burpee_count_actual: reps})

    {:ok, view, _} = live(conn, ~p"/progress")

    assert has_element?(
             view,
             "#progress-gauge-six_count[data-kind=best] .progress-gauge-number",
             "130"
           )

    assert has_element?(view, "#progress-gauge-six_count", "of 150")
  end

  test "the streak counts weeks in a row at the target, this one once it is met", %{
    conn: conn,
    user: user
  } do
    {:ok, view, _} = live(conn, ~p"/progress")
    refute has_element?(view, "#history-streak")

    free_form_session_fixture(user, %{duration_sec_actual: 4_800})
    {:ok, view, _} = live(conn, ~p"/progress")

    assert has_element?(
             view,
             "#history-streak[aria-label='1 week in a row at the weekly target'] .hero-fire"
           )
  end

  test "under Days you trained, a week at target has a flame, lit only in the current streak", %{
    conn: conn,
    user: user
  } do
    today = Date.utc_today()
    two_weeks_ago = DateTime.add(DateTime.utc_now(:second), -14 * 86_400, :second)
    free_form_session_fixture(user, %{duration_sec_actual: 4_800, completed_at: two_weeks_ago})
    free_form_session_fixture(user, %{duration_sec_actual: 4_800})
    {:ok, view, _} = live(conn, ~p"/progress")

    this_week = Date.beginning_of_week(today)
    earlier = Date.add(this_week, -14)
    # This week is met: the first week of the current streak.
    assert has_element?(
             view,
             "#home-history-flame-#{this_week}[data-step='1'][role=img][aria-label$='in your streak']"
           )

    # Two weeks ago was met, then a week missed: its flame is not in the streak.
    assert has_element?(view, "#home-history-flame-#{earlier}[role=img]")
    refute has_element?(view, "#home-history-flame-#{earlier}[data-step]")
    refute has_element?(view, "#home-history-flame-#{Date.add(this_week, -7)}")
  end

  test "the page is Progress", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/progress")
    # Progress is titled by your level; it is still named Progress for screen readers.
    assert has_element?(view, "#home-history-heading[aria-label^='Progress, Level']", "Level")
  end

  test "with nothing to summarize, Progress says nothing for the coach", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/progress")
    refute has_element?(view, "#history-coach-summary")
  end

  test "a note Claude writes arrives on an open Progress", %{conn: conn, user: user} do
    free_form_session_fixture(user)
    summary_fixture(user, "Last week's note.", "Last week's look back.")

    {:ok, view, _} = live(conn, ~p"/progress")
    assert has_element?(view, "#history-coach-summary", "Last week's look back.")

    fresh = summary_fixture(user, "This week's note.", "This week's look back.")
    Summary.broadcast(Scope.for_user(user), fresh)
    assert has_element?(view, "#history-coach-summary", "This week's look back.")
  end

  test "a type's name hides its line, and hiding the last one shows both again", %{
    conn: conn,
    user: user
  } do
    six = free_form_session_fixture(user, %{duration_sec_actual: 1_200})

    seal =
      free_form_session_fixture(user, %{burpee_type: "navy_seal", duration_sec_actual: 1_200})

    {:ok, view, _} = live(conn, ~p"/progress")
    refute has_element?(view, "[data-hidden]")

    view |> element("#home-history-show-six-count") |> render_click()
    assert has_element?(view, "#home-history-show-six-count[aria-pressed=false]")
    # A hidden line's points take no tap and no focus.
    assert has_element?(view, "[data-hidden][inert] #home-history-point-#{six.id}")
    refute has_element?(view, "[data-hidden] #home-history-point-#{seal.id}")

    view |> element("#home-history-show-navy-seal") |> render_click()
    refute has_element?(view, "[data-hidden]")
    assert has_element?(view, "#home-history-show-six-count[aria-pressed=true]")
  end

  test "one burpee type alone is named above the chart and cannot be hidden", %{
    conn: conn,
    user: user
  } do
    free_form_session_fixture(user, %{duration_sec_actual: 1_200})
    {:ok, view, _} = live(conn, ~p"/progress")
    assert has_element?(view, "#home-history-show-six-count[disabled][aria-pressed=true]")
    refute has_element?(view, "#home-history-show-navy-seal")
  end
end
