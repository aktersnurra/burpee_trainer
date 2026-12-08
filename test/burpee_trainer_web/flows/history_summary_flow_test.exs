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

  test "the coach's look back heads Progress, above its note", %{
    conn: conn,
    user: user
  } do
    goal_fixture(user, %{burpee_count_target: 150})
    free_form_session_fixture(user, %{duration_sec_actual: 1_500})
    summary_fixture(user, "Best so far 25 of 150 reps.", "Six-count held at 25 reps.")

    {:ok, view, _} = live(conn, ~p"/progress")
    header = text(view, "#history-header")
    assert has_element?(view, "#history-level", "1A")
    # The week's minutes live in the progress row above, not again in the header.
    refute header =~ "min this week"
    assert has_element?(view, "#history-progress #home-week-duration", "25 / 80 min")
    # Each type's goal reads in its own gauge.
    assert has_element?(view, "#progress-gauge-six_count[data-kind=goal]", "Goal 150 by")
    assert has_element?(view, "#progress-gauge-navy_seal[data-kind=none]", "No sessions yet")
    # Progress reads the coach's look back; the note about what's next is for Home.
    assert has_element?(view, "#history-header p#history-coach-summary", "Six-count held")
    refute has_element?(view, "#history-coach-summary", "Best so far")
    # What the coach left sits on Progress too: its note about what is next.
    assert has_element?(view, "#home-coach-panel #home-coach-note", "Best so far")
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
    assert has_element?(view, "#progress-gauge-navy_seal", "Goal 60 by")
    # One chart, each type on its own axis topped by its goal.
    assert has_element?(view, "#home-history-trend-axis-six-count", "150")
    assert has_element?(view, "#home-history-trend-axis-navy-seal", "60")
  end

  test "a goal on a rising line shows when it will be reached", %{conn: conn, user: user} do
    goal_fixture(user, %{
      burpee_count_target: 150,
      date_target: Date.to_iso8601(Date.add(Date.utc_today(), 60))
    })

    for {weeks_ago, reps} <- [{3, 100}, {2, 110}, {1, 120}, {0, 130}] do
      completed_at =
        DateTime.add(DateTime.utc_now(:second), -7 * weeks_ago * 86_400 - 60, :second)

      free_form_session_fixture(user, %{
        duration_sec_actual: 1_200,
        burpee_count_actual: reps,
        completed_at: completed_at
      })
    end

    {:ok, view, _} = live(conn, ~p"/progress")
    assert has_element?(view, "#progress-gauge-six_count .progress-course-on", "On course for")
  end

  test "with no goal, the best shows, not the latest", %{conn: conn, user: user} do
    for reps <- [110, 130, 120],
        do:
          free_form_session_fixture(user, %{duration_sec_actual: 1_200, burpee_count_actual: reps})

    {:ok, view, _} = live(conn, ~p"/progress")

    assert has_element?(
             view,
             "#progress-gauge-six_count[data-kind=best] .progress-gauge-number",
             "130"
           )

    # Goals come from the coach, confirmed on the Coach page; Progress only reads them.
    refute has_element?(view, "#progress-gauge-six_count button")
  end

  test "after the first workout, its result is the best, measured against the next level",
       %{conn: conn, user: user} do
    free_form_session_fixture(user, %{duration_sec_actual: 1_200, burpee_count_actual: 110})
    {:ok, view, _} = live(conn, ~p"/progress")

    assert has_element?(
             view,
             "#progress-gauge-six_count[data-kind=best] .progress-gauge-number",
             "110"
           )

    # The next level is said once, under each type's best, ticked once the best is past it.
    assert has_element?(
             view,
             "#progress-gauge-six_count .progress-gauge-needs[data-met=true]",
             "1B needs 50"
           )

    assert has_element?(view, "#progress-gauge-six_count .progress-gauge-needs .hero-check")

    assert has_element?(
             view,
             "#progress-gauge-navy_seal .progress-gauge-needs[data-met=false]",
             "1B needs 20"
           )

    refute has_element?(view, "#progress-gauge-navy_seal .progress-gauge-needs .hero-check")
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

  test "with nothing to summarize, neither Home nor Progress shows the coach", %{
    conn: conn
  } do
    {:ok, home, _} = live(conn, ~p"/")
    refute has_element?(home, "#home-coach-panel")
    {:ok, view, _} = live(conn, ~p"/progress")
    refute has_element?(view, "#history-coach-summary")
    refute has_element?(view, "#history-look-back")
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

  test "the coach section on Progress: this week, then Claude's note, then goals", %{
    conn: conn,
    user: user
  } do
    summary_fixture(user, "Two easy sessions left this week.")
    free_form_session_fixture(user, %{duration_sec_actual: 1_200})
    queue_fixture(user, plan_fixture(user), date: Date.end_of_week(Date.utc_today()))
    {:ok, view, _} = live(conn, ~p"/progress")
    html = render(view)

    positions =
      for id <- ~w[home-coach-week home-coach-note home-coach-goals] do
        {index, _} = :binary.match(html, ~s(id="#{id}"))
        index
      end

    assert positions == Enum.sort(positions)
    assert has_element?(view, "#home-coach-note", "Two easy sessions left this week.")

    # The week: today's session done, then what is queued for the rest of it.
    assert has_element?(
             view,
             "#home-coach-panel #home-coach-week [data-status=done]",
             "Six-count"
           )

    assert has_element?(view, "#home-coach-panel #home-coach-week [data-status=planned]")
    assert has_element?(view, "#home-coach-week .coach-week-type.progress-key-six-count")
  end

  defp text(view, selector),
    do:
      view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query(selector) |> LazyHTML.text()
end
