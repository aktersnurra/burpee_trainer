defmodule BurpeeTrainerWeb.HomeLiveTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.{Repo, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Policy
  alias BurpeeTrainer.Workouts.{WorkoutPlan, WorkoutSession}

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    {:ok, conn: init_test_session(conn, %{user_id: user.id}), user: user}
  end

  describe "arriving from a save" do
    test "the day's tick pops in, once", %{
      conn: conn,
      user: user
    } do
      now = DateTime.utc_now(:second)

      free_form_session_fixture(user, %{
        duration_sec_actual: 600,
        completed_at: DateTime.add(now, -60)
      })

      saved = free_form_session_fixture(user, %{duration_sec_actual: 600})

      {:ok, view, _} = live(conn, ~p"/?#{%{saved: saved.id}}")
      today = Date.day_of_week(DateTime.to_date(now))
      assert has_element?(view, "#home-week-day-#{today}[data-done] .week-day-arrived")

      # Once it has played, the address loses the save, so a reload is an ordinary Home.
      assert_patch(view, ~p"/", 2_500)
      refute has_element?(view, ".week-day-arrived")
    end

    test "another athlete's session, or no session, is an ordinary Home", %{
      conn: conn,
      user: user
    } do
      free_form_session_fixture(user, %{duration_sec_actual: 600})
      stranger = free_form_session_fixture(user_fixture(), %{duration_sec_actual: 600})

      for saved <- [stranger.id, "not-a-session"] do
        {:ok, view, _} = live(conn, ~p"/?#{%{saved: saved}}")
        assert has_element?(view, "#home-done-today")
        refute has_element?(view, ".week-day-arrived")
      end
    end

    test "a save that meets the week's target lights its flame the first time Progress opens", %{
      conn: conn,
      user: user
    } do
      now = DateTime.utc_now(:second)
      {:ok, slot} = Policy.required_slot(Scope.for_user(user), now)

      free_form_session_fixture(user, %{
        duration_sec_actual: slot.weekly_target_sec - 600,
        completed_at: DateTime.add(now, -60)
      })

      saved = free_form_session_fixture(user, %{duration_sec_actual: 600})
      flame = "#home-history-flame-#{Date.to_iso8601(slot.week_start)}"

      {:ok, view, _} = live(conn, ~p"/?#{%{saved: saved.id}}")
      render_patch(view, ~p"/progress")
      assert has_element?(view, "#{flame}.home-history-flame-new")

      render_patch(view, ~p"/")
      render_patch(view, ~p"/progress")
      refute has_element?(view, "#{flame}.home-history-flame-new")
    end
  end

  test "a trained day points to the coach, and what the coach left reads on Progress", %{
    conn: conn,
    user: user
  } do
    queue_fixture(user)
    summary_fixture(user, "You held pace to the end.")
    free_form_session_fixture(user, %{duration_sec_actual: 1_200})

    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, ~s(#nav-coach[href^="https://claude.ai/new?q=Review+today"]))
    refute has_element?(view, "#home-action")

    view |> element("#nav-progress") |> render_click()
    assert has_element?(view, "#history-page #history-coach-summary", "You held pace to the end.")
  end

  test "an empty Progress says so and shows no chart or days", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    view = history_route(conn, view)
    assert has_element?(view, "#home-history-empty")
    refute has_element?(view, "#home-history-weekly, #home-history-reps")
    home_route(conn, view)
  end

  test "the bar is on both screens, says where you are, and names every control", %{
    conn: conn,
    user: user
  } do
    queue_fixture(user)
    {:ok, view, _} = live(conn, ~p"/")
    controls = ~w[nav-home nav-workouts home-start-camera home-start-warmup home-action
      nav-progress nav-coach]

    for {path, current} <- [{"/progress", "nav-progress"}, {"/", "nav-home"}] do
      render_patch(view, path)
      for id <- controls, do: assert(has_element?(view, "nav#nav-bar ##{id}[aria-label]"))
      assert has_element?(view, "##{current}[aria-current=page]")
    end

    render_click(view, "open_chooser", %{})
    assert has_element?(view, "#nav-workouts[aria-current=true]")
    refute has_element?(view, "#nav-home[aria-current]")
  end

  test "play starts the workout from Progress too", %{conn: conn, user: user} do
    queue_fixture(user)
    {:ok, view, _} = live(conn, ~p"/progress")
    view |> element("#home-action") |> render_click()
    session = Workouts.current_started_session(Scope.for_user(user))
    assert_redirect(view, ~p"/session/#{session.id}")
  end

  test "a workout picked on Progress shows on Home", %{conn: conn, user: user} do
    plan = plan_fixture(user)
    {:ok, view, _} = live(conn, ~p"/progress")
    view |> element("#nav-workouts") |> render_click()
    view |> element("#home-alternative-plan-#{plan.id}-select") |> render_click()
    assert_patch(view, "/")
    assert has_element?(view, "#home-workout-name", plan.name)
    assert has_element?(view, "#home-alternatives-panel[hidden]")
  end

  test "after training play opens the library, and the workout picked there can be started", %{
    conn: conn,
    user: user
  } do
    plan = plan_fixture(user)
    complete_history(user, DateTime.utc_now(:second), 1_200)
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#home-done-today")
    view |> element("#home-choose") |> render_click()
    view |> element("#home-alternative-plan-#{plan.id}-select") |> render_click()

    assert has_element?(view, "#home-workout-name", plan.name)
    view |> element("#home-action") |> render_click()
    session = Workouts.current_started_session(Scope.for_user(user))
    assert_redirect(view, ~p"/session/#{session.id}")
  end

  test "with a session in progress the library stays shut", %{conn: conn, user: user} do
    plan = plan_fixture(user)
    {:ok, _} = Workouts.start_plan(Scope.for_user(user), plan.id, Ecto.UUID.generate())
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#nav-workouts[disabled]")
    render_click(view, "open_chooser", %{})
    assert has_element?(view, "#home-alternatives-panel[hidden]")
  end

  test "the sets open under the coach's reason; a workout picked by hand shows them at once", %{
    conn: conn,
    user: user
  } do
    plan = plan_fixture(user)
    queue_fixture(user, plan, reason: "One more rep in each set.")
    {:ok, view, _} = live(conn, ~p"/")
    # Folded away, the sets are out of the keyboard's and the screen reader's way.
    assert has_element?(view, "#home-summary[aria-expanded=false]")
    assert has_element?(view, "#home-expansion-content[inert][aria-hidden=true] #home-sets")
    view |> element("#home-summary") |> render_click()
    assert has_element?(view, "#home-summary[aria-expanded=true]")
    refute has_element?(view, "#home-expansion-content[inert]")

    render_click(view, "select_alternative", %{"id" => "#{plan.id}", "kind" => "plan"})
    refute has_element?(view, "#home-summary, #home-expansion-content[inert]")
    assert has_element?(view, "#home-sets")
  end

  test "the start toggles render as this device remembers them, from the first paint", %{
    conn: conn,
    user: user
  } do
    queue_fixture(user)

    conn =
      conn
      |> put_req_cookie("burpee_start_camera", "1")
      |> put_req_cookie("burpee_start_warmup", "0")

    # The page load, before any script runs.
    page = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()
    assert LazyHTML.attribute(page["#home-start-camera"], "aria-pressed") == ["true"]
    assert LazyHTML.attribute(page["#home-start-warmup"], "aria-pressed") == ["false"]

    # The join, with the choices the browser reads from the same cookies.
    {:ok, view, _} =
      conn
      |> put_connect_params(%{"start_choices" => %{"camera" => true, "warmup" => false}})
      |> live(~p"/")

    assert has_element?(view, "#home-start-camera[aria-pressed=true]")
    assert has_element?(view, "#home-start-warmup[aria-pressed=false]")

    # The account remembers the last choice, for the workout card in Claude.
    render_hook(view, "start_choice", %{"choice" => "warmup", "pressed" => true})

    assert BurpeeTrainer.Accounts.start_choices(BurpeeTrainer.Accounts.Scope.for_user(user)) ==
             %{"camera" => true, "warmup" => true}
  end

  test "the drawer's tabs sit above its list, which says when a tab is empty", %{
    conn: conn,
    user: user
  } do
    queue_fixture(user)
    {:ok, view, _} = live(conn, ~p"/")
    view |> element("#home-summary") |> render_click()
    assert has_element?(view, "#home-alternatives-panel[hidden] #home-alternatives-toolbar")
    refute has_element?(view, "#home-other-workouts")
    render_click(view, "open_chooser", %{})

    assert has_element?(
             view,
             "#home-alternatives-panel:not([hidden]) #home-alternatives-toolbar > [role=tablist]"
           )

    assert has_element?(view, "#home-alternatives-toolbar ~ #home-alternatives")
    assert has_element?(view, "#home-tab-workouts[role=tab][aria-selected=true]")
    view |> element("#home-tab-videos") |> render_click()

    empty_text =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#home-alternatives-empty")
      |> LazyHTML.text()
      |> String.trim()

    assert empty_text == "No videos yet."
    assert has_element?(view, "#home-tab-videos[role=tab][aria-selected=true]")
  end

  test "the drawer's filters start on every level from the athlete's up and narrow the list", %{
    conn: conn,
    user: user
  } do
    queue_fixture(user)
    easy = plan_fixture(user, %{name: "Easy ten", target_reps: 10})
    {:ok, view, _} = live(conn, ~p"/")
    view |> element("#home-summary") |> render_click()
    render_click(view, "open_chooser", %{})
    assert has_element?(view, "#home-filter-toggle[aria-expanded=false][aria-label=Filter]")
    view |> element("#home-filter-toggle") |> render_click()
    assert has_element?(view, "#home-filter-toggle[aria-expanded=true]")
    # A new athlete is at 1A, so every level is on, and both types.
    assert has_element?(view, "#home-level-level_1a[aria-pressed=true]")
    assert has_element?(view, "#home-level-graduated[aria-pressed=true]")
    assert has_element?(view, "#home-type-six_count[aria-pressed=true]")
    assert has_element?(view, "#home-alternative-plan-#{easy.id}")

    view |> element("#home-level-level_1a") |> render_click()
    assert has_element?(view, "#home-level-level_1a[aria-pressed=false]")
    refute has_element?(view, "#home-alternative-plan-#{easy.id}")
    view |> element("#home-type-navy_seal") |> render_click()
    view |> element("#home-type-six_count") |> render_click()
    assert has_element?(view, "#home-alternatives-empty", "No workouts match these filters.")

    view |> element("#home-filter-reset") |> render_click()
    assert has_element?(view, "#home-level-level_1a[aria-pressed=true]")
    assert has_element?(view, "#home-alternative-plan-#{easy.id}")
  end

  test "alternative rows carry real metadata; a tap uses a workout or starts a video", %{
    conn: conn,
    user: user
  } do
    recommendation = queue_fixture(user)
    plan = Repo.get!(BurpeeTrainer.Workouts.WorkoutPlan, elem(recommendation.workout, 1))
    video = video_fixture(%{duration_sec: 1200, burpee_count: 60})
    unknown = video_fixture()
    {:ok, view, _} = live(conn, ~p"/")
    view |> element("#home-summary") |> render_click()
    render_click(view, "open_chooser", %{})

    assert has_element?(
             view,
             "#home-alternative-plan-#{plan.id}",
             "#{plan.target_reps} six-count"
           )

    view |> element("#home-alternative-plan-#{plan.id}-select") |> render_click()
    assert has_element?(view, "#home-workout-name", plan.name)
    assert has_element?(view, "#home-alternatives-panel[hidden]")
    assert Repo.aggregate(WorkoutSession, :count) == 0
    render_click(view, "open_chooser", %{})
    view |> element("#home-tab-videos") |> render_click()

    assert has_element?(
             view,
             "#home-alternative-video-#{video.id}",
             "60 six-count"
           )

    # A video without a known count has no level, so it is not listed.
    refute has_element?(view, "#home-alternative-video-#{unknown.id}")
    assert has_element?(view, "#home-workout-name", plan.name)
    view |> element("#home-alternative-video-#{video.id}-select") |> render_click()
    session = Workouts.current_started_session(Scope.for_user(user))
    assert session.workout_video_id == video.id
    assert_redirect(view, ~p"/videos/#{video.id}/session/#{session.id}")
  end

  test "Start reuses the rendered token for duplicate delivery and rejects a forged token", %{
    conn: conn,
    user: user
  } do
    queue_fixture(user)
    {:ok, view, _html} = live(conn, ~p"/")

    [client_session_id] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#home-action")
      |> LazyHTML.attribute("phx-value-client_session_id")

    render_click(view, "start_workout", %{"client_session_id" => Ecto.UUID.generate()})
    assert Repo.aggregate(WorkoutSession, :count) == 0

    render_click(view, "start_workout", %{"client_session_id" => client_session_id})

    [session] = Repo.all(WorkoutSession)

    assert {:ok, replayed} =
             Workouts.start_plan(
               Scope.for_user(user),
               session.plan_id,
               client_session_id
             )

    assert replayed.id == session.id
    assert Repo.aggregate(WorkoutSession, :count) == 1
    assert session.client_session_id == client_session_id
    assert_redirect(view, ~p"/session/#{session.id}")
  end

  test "today at target opens actual inline history, not another workout", %{
    conn: conn,
    user: user
  } do
    saved = complete_history(user, DateTime.utc_now(:second), 4_800)
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#home-done-today")
    refute has_element?(view, "#home-week-complete")
    refute has_element?(view, "#home-action")
    view = history_route(conn, view)
    assert has_element?(view, "#home-history-trend")
    # A point opens its session under the chart: the row has the numbers.
    view |> element("#home-history-point-#{saved.id}") |> render_click()
    assert has_element?(view, "#home-history-session-#{saved.id}", "20 six-count")
    assert has_element?(view, "#home-history-session-#{saved.id}", "1:20:00")

    assert Repo.reload!(saved) == saved
  end

  test "failed deletion says so in place and the session can still close", %{
    conn: conn,
    user: user
  } do
    saved = complete_history(user, DateTime.utc_now(:second), 1_200)
    {:ok, view, _} = live(conn, ~p"/")
    view = history_route(conn, view)
    view |> element("#home-history-point-#{saved.id}") |> render_click()
    view |> element("#home-history-delete-#{saved.id}") |> render_click()
    Repo.delete!(saved)
    view |> element("#home-history-delete-#{saved.id}") |> render_click()
    # The session is gone, so its row is too; Progress says so at the top.
    assert has_element?(view, "#home-history-error[role=status]", "Couldn’t delete this session")
    refute has_element?(view, "#home-history-delete-#{saved.id}")
  end

  test "History deletion requires confirmation and refreshes owned progress", %{
    conn: conn,
    user: user
  } do
    saved = complete_history(user, DateTime.utc_now(:second), 4_800)
    foreign = complete_history(user_fixture(), DateTime.utc_now(:second), 1200)
    {:ok, view, _} = live(conn, ~p"/")
    view = history_route(conn, view)

    trash = "#home-history-delete-#{saved.id}"
    view |> element("#home-history-point-#{saved.id}") |> render_click()
    # The first tap on the trash arms it; closing the session lets go of it.
    view |> element(trash) |> render_click()

    assert has_element?(
             view,
             "#{trash}[aria-label='Confirm delete session']"
           )

    view |> element("#home-history-point-#{saved.id}") |> render_click()
    refute has_element?(view, trash)
    assert Repo.reload!(saved) == saved
    view |> element("#home-history-point-#{saved.id}") |> render_click()
    refute has_element?(view, "#{trash}[aria-label='Confirm delete session']")
    view |> element(trash) |> render_click()
    view |> element(trash) |> render_click()
    assert Repo.get(WorkoutSession, saved.id) == nil
    assert Repo.reload!(foreign) == foreign
    refute has_element?(view, "#home-history-session-#{saved.id}")
    assert has_element?(view, "#home-history-empty")
    refute has_element?(view, "#home-history-weekly")
    view = home_route(conn, view)
    assert has_element?(view, "#home-week-duration", "0 of 80 min")
  end

  test "Home priority renders done today before week complete", %{conn: conn, user: user} do
    complete_history(user, DateTime.utc_now(:second), 4_800)
    _recommendation = queue_fixture(user)

    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#home-done-today")
    refute has_element?(view, "#home-week-complete")
    refute has_element?(view, "#home-ready-recommendation")
  end

  test "Resume uses the exact started session without creating another", %{conn: conn, user: user} do
    recommendation = queue_fixture(user)

    assert {:ok, started} =
             Workouts.start_plan(
               Scope.for_user(user),
               elem(recommendation.workout, 1),
               Ecto.UUID.generate()
             )

    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#resume-recommended-workout[phx-value-session-id='#{started.id}']")

    assert has_element?(
             view,
             "#home-ready-recommendation[phx-hook='HomePendingSession'][data-session-id='#{started.id}'][data-content-hash='#{started.content_hash}']"
           )

    assert has_element?(view, "#home-session-state", "In progress")

    # Resuming starts like a new workout, so its camera and warmup can be changed here.
    for id <- ~w[home-start-camera home-start-warmup] do
      assert has_element?(
               view,
               "#nav-bar ##{id}[phx-hook=HomeStartChoice][phx-update=ignore]"
             )
    end

    view |> element("#resume-recommended-workout") |> render_click()
    assert_redirect(view, ~p"/session/#{started.id}")
    assert Repo.aggregate(WorkoutSession, :count) == 1
  end

  test "failed Resume restores a usable workspace when the rendered session disappears", %{
    conn: conn,
    user: user
  } do
    recommendation = queue_fixture(user)

    {:ok, started} =
      Workouts.start_plan(
        Scope.for_user(user),
        elem(recommendation.workout, 1),
        Ecto.UUID.generate()
      )

    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#resume-recommended-workout")
    refute has_element?(view, "#home-summary")

    Repo.delete!(started)
    view |> element("#resume-recommended-workout") |> render_click()

    refute has_element?(view, "#resume-recommended-workout")
    assert has_element?(view, "#home-summary")
    view |> element("#home-summary") |> render_click()
    assert has_element?(view, "#home-expansion[data-open='true']")
    assert has_element?(view, "#home-sets")
    assert has_element?(view, "#home-action[aria-label='Start workout'] .hero-play-solid")
    assert Workouts.current_started_session(Scope.for_user(user)) == nil
    assert Repo.aggregate(WorkoutSession, :count) == 0
  end

  test "History opening moves focus to its heading and going Home restores it as it was",
       %{
         conn: conn,
         user: user
       } do
    complete_history(user, DateTime.add(DateTime.utc_now(:second), -90 * 86400), 1200)
    {:ok, view, _} = live(conn, ~p"/")
    before = :sys.get_state(view.pid).socket

    view = history_route(conn, view)
    assert view.pid == before.root_pid
    html = render(view) |> LazyHTML.from_fragment()

    [commands] =
      LazyHTML.query(html, "#home-history-heading") |> LazyHTML.attribute("phx-mounted")

    assert [["focus", %{"to" => "#home-history-heading"}]] = Jason.decode!(commands)
    refute has_element?(view, "#home-page")
    view = home_route(conn, view)
    refute has_element?(view, "#home-history")
    assert has_element?(view, "#home-page")

    after_close = :sys.get_state(view.pid).socket
    assert_workspace_unchanged(before, after_close)
    assert after_close.redirected == nil
  end

  test "History inspection ignores hostile or hidden IDs and never mutates sessions", %{
    conn: conn,
    user: user
  } do
    now = DateTime.utc_now(:second)
    owned = complete_history(user, now, 1200)
    foreign = complete_history(user_fixture(), now, 1200)
    deleted = complete_history(user, now, 1200)
    Repo.delete!(deleted)

    plan = workout_plan_draft_fixture(user)
    plan = plan |> WorkoutPlan.publish_changeset(DateTime.utc_now(:second)) |> Repo.update!()
    {:ok, started} = Workouts.start_plan(Scope.for_user(user), plan.id, Ecto.UUID.generate())

    old = complete_history(user, DateTime.add(now, -100 * 86400), 1200)
    future = complete_history(user, DateTime.add(now, 3600), 1200)
    {:ok, view, _} = live(conn, ~p"/")
    render_click(view, "history_session", %{"id" => to_string(owned.id)})
    refute has_element?(view, "#home-history")
    assert Repo.reload!(owned) == owned
    view = history_route(conn, view)
    before = :sys.get_state(view.pid).socket.assigns

    for params <- [
          %{},
          %{"id" => "1junk"},
          %{"id" => "-1"},
          %{"id" => "0"},
          %{"id" => %{}},
          %{"id" => to_string(foreign.id)},
          %{"id" => to_string(deleted.id)},
          %{"id" => to_string(started.id)},
          %{"id" => to_string(old.id)},
          %{"id" => to_string(future.id)}
        ] do
      render_click(view, "history_session", params)
      after_event = :sys.get_state(view.pid).socket.assigns
      assert after_event.history_selected_session == before.history_selected_session
    end

    for rejected <- [foreign, deleted, started, old, future] do
      refute has_element?(view, "#home-history-session-#{rejected.id}")
    end

    assert Repo.get(WorkoutSession, deleted.id) == nil
    for saved <- [owned, foreign, started, old, future], do: assert(Repo.reload!(saved) == saved)
  end

  test "today actual totals and the chart's points use both types without a second Start",
       %{conn: conn, user: user} do
    now = DateTime.utc_now(:second)
    first = complete_history(user, now, 600)

    second =
      complete_history(user, now, 900,
        burpee_type: :navy_seal,
        workout_type_snapshot: :navy_seal,
        burpee_count_actual: 7,
        display_name_snapshot: "Evening sets",
        mood: 1
      )

    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#home-done-today h1", "Done for today")
    # How it went is the coach's to say: Home shows no result.
    refute has_element?(view, "#home-done-today", "Evening sets")
    refute has_element?(view, "#home-done-today", "reps")
    refute has_element?(view, "#home-action, #home-other-workouts")

    view = history_route(conn, view)
    refute has_element?(view, "#home-page")

    for row <- [first, second] do
      assert has_element?(view, "#home-history-point-#{row.id}")
    end

    view = home_route(conn, view)
    assert has_element?(view, "#home-page")
  end

  test "unfinished session stays reachable even after today's target", %{
    conn: conn,
    user: user
  } do
    recommendation = queue_fixture(user)

    {:ok, started} =
      Workouts.start_plan(
        Scope.for_user(user),
        elem(recommendation.workout, 1),
        Ecto.UUID.generate()
      )

    complete_history(user, DateTime.utc_now(:second), 4800)
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#resume-recommended-workout[phx-value-session-id='#{started.id}']")
    refute has_element?(view, "#home-done-today, #home-week-complete, #home-action")
    view = history_route(conn, view)
    view = home_route(conn, view)

    render_click(view, "start_workout", %{"client_session_id" => Ecto.UUID.generate()})

    assert Workouts.current_started_session(Scope.for_user(user)).id == started.id
    assert Repo.reload!(started) == started
    assert Repo.aggregate(WorkoutSession, :count) == 2
    view |> element("#resume-recommended-workout") |> render_click()
    assert_redirect(view, ~p"/session/#{started.id}")
  end

  test "unfinished Home video keeps its exact route and snapshot after today's target", %{
    conn: conn,
    user: user
  } do
    video = video_fixture(%{duration_sec: 1200, burpee_count: 60})

    {:ok, started} =
      Workouts.start_video(Scope.for_user(user), video.id, Ecto.UUID.generate())

    complete_history(user, DateTime.utc_now(:second), 4800)
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#resume-recommended-workout[phx-value-session-id='#{started.id}']")
    refute has_element?(view, "#home-done-today, #home-week-complete, #home-action")
    view = history_route(conn, view)
    view = home_route(conn, view)

    render_click(view, "start_workout", %{"client_session_id" => Ecto.UUID.generate()})

    render_click(view, "select_alternative", %{"kind" => "video", "id" => to_string(video.id)})
    assert Workouts.current_started_session(Scope.for_user(user)).id == started.id
    assert Repo.reload!(started) == started
    assert started.source_kind == :video
    assert started.workout_video_id == video.id
    assert Repo.aggregate(WorkoutSession, :count) == 2
    view |> element("#resume-recommended-workout") |> render_click()
    assert_redirect(view, ~p"/videos/#{video.id}/session/#{started.id}")
  end

  defp history_route(_conn, view) do
    view |> element("#nav-progress") |> render_click()
    assert_patch(view, "/progress")
    refute has_element?(view, "#home-page")
    assert has_element?(view, "#home-history-heading[tabindex='-1'][phx-mounted]")
    view
  end

  defp home_route(_conn, view) do
    view |> element("#nav-home") |> render_click()
    assert_patch(view, "/")
    view
  end

  defp assert_workspace_unchanged(before, after_socket) do
    keys = [
      :home_next,
      :start_client_session_id,
      :expanded?,
      :active_tab,
      :started_session,
      :slot
    ]

    assert Map.take(before.assigns, keys) == Map.take(after_socket.assigns, keys)
  end

  test "an opened session carries its tags", %{conn: conn, user: user} do
    completed_at = DateTime.utc_now(:second)
    tagged = complete_history(user, completed_at, 1_200, tags: "heat, low_energy")
    plain = complete_history(user, DateTime.add(completed_at, -1, :second), 1_200)
    {:ok, view, _} = live(conn, ~p"/")
    view = history_route(conn, view)
    view |> element("#home-history-point-#{tagged.id}") |> render_click()

    assert has_element?(
             view,
             "#home-history-session-#{tagged.id}",
             "Heat, Low energy"
           )

    view |> element("#home-history-point-#{plain.id}") |> render_click()
    refute has_element?(view, "#home-history-session-#{plain.id}", "Heat")
  end

  defp complete_history(user, completed_at, duration_sec, attrs \\ []) do
    %WorkoutSession{
      user_id: user.id,
      state: :completed,
      source_kind: :manual,
      display_name_snapshot: "Historical workout",
      workout_type_snapshot: :six_count,
      burpee_type: :six_count,
      burpee_count_actual: 20,
      duration_sec_actual: duration_sec,
      completed_at: completed_at,
      capture_mode: :logged
    }
    |> struct!(attrs)
    |> Repo.insert!()
  end
end
