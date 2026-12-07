defmodule BurpeeTrainerWeb.WorkspaceReentryTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.{Repo, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Memory
  alias BurpeeTrainer.Workouts.{WorkoutPlan, WorkoutSession}

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    %{conn: init_test_session(conn, %{user_id: user.id}), user: user}
  end

  test "plan and video rows replay after visits to Progress and stay usable", %{
    conn: conn,
    user: user
  } do
    plan = plan_fixture(user, %{target_reps: 10})
    video = video_fixture(%{burpee_count: 10, duration_sec: 120})
    {:ok, view, _} = live(conn, ~p"/")
    view |> element("#home-summary") |> render_click()
    rows = Repo.all(WorkoutPlan)
    sessions = Workouts.list_sessions(Scope.for_user(user))

    for {tab, row} <- [
          {"workouts", "#home-alternative-plan-#{plan.id}-select"},
          {"videos", "#home-alternative-video-#{video.id}-select"}
        ] do
      render_click(view, "open_chooser")
      render_click(view, "tab", %{"tab" => tab})
      assert has_element?(view, row)
      before = workspace(view)

      for _ <- 1..2 do
        roundtrip(view)
        assert has_element?(view, row)
        assert workspace(view) == before
        assert has_element?(view, "#home-expansion[data-open=true]")
        assert Repo.all(WorkoutPlan) == rows
        assert Workouts.list_sessions(Scope.for_user(user)) == sessions
        assert Memory.list(Scope.for_user(user)) == []
      end

      if tab == "workouts" do
        view |> element(row) |> render_click()
        assert :sys.get_state(view.pid).socket.assigns.home_selection.plan.id == plan.id
      end
    end

    view |> element("#home-alternative-video-#{video.id}-select") |> render_click()
    started = Workouts.current_started_session(Scope.for_user(user))
    assert started.workout_video_id == video.id
    assert_redirect(view, ~p"/videos/#{video.id}/session/#{started.id}")
  end

  test "deleting today's completion restores an existing user's immediately startable fallback",
       %{conn: conn, user: user} do
    plan_fixture(user)
    saved = complete(user)
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#home-done-today")
    assert :sys.get_state(view.pid).socket.assigns.home_selection == nil
    delete_completion(view, saved)
    close_history(view)
    selected = :sys.get_state(view.pid).socket.assigns.home_selection
    assert selected.plan.id
    assert {:ok, _} = Workouts.verify_home_selection(Scope.for_user(user), selected)
    assert has_element?(view, "#home-action[aria-label='Start workout']:not([disabled])")
    view |> element("#home-action") |> render_click()
    started = Workouts.current_started_session(Scope.for_user(user))
    assert started.plan_id == selected.plan.id
    assert_redirect(view, ~p"/session/#{started.id}")
  end

  test "deleting the only completion restores the first-use starter", %{
    conn: conn,
    user: user
  } do
    saved = complete(user)
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, "#home-done-today")
    delete_completion(view, saved)
    close_history(view)
    assert has_element?(view, "#home-action[aria-label='Start workout']:not([disabled])")
    assert :sys.get_state(view.pid).socket.assigns.home_selection.plan.name == "Starter Six-Count"
    assert Workouts.list_sessions(Scope.for_user(user)) == []
  end

  defp workspace(view) do
    :sys.get_state(view.pid).socket.assigns
    |> Map.take([
      :home_selection,
      :active_tab,
      :expanded?,
      :chooser_open?,
      :start_client_session_id
    ])
  end

  defp roundtrip(view) do
    pid = view.pid
    render_patch(view, "/progress")
    close_history(view)
    assert view.pid == pid
  end

  defp close_history(view) do
    render_patch(view, "/")
  end

  defp delete_completion(view, saved) do
    pid = view.pid
    render_patch(view, "/progress")
    view |> element("#home-history-point-#{saved.id}") |> render_click()
    # The first tap on the trash arms it; the second deletes.
    view |> element("#home-history-delete-#{saved.id}") |> render_click()
    view |> element("#home-history-delete-#{saved.id}") |> render_click()
    assert Repo.get(WorkoutSession, saved.id) == nil
    assert view.pid == pid
  end

  defp complete(user) do
    Repo.insert!(%WorkoutSession{
      user_id: user.id,
      state: :completed,
      source_kind: :manual,
      display_name_snapshot: "Saved",
      workout_type_snapshot: :six_count,
      burpee_type: :six_count,
      burpee_count_actual: 20,
      duration_sec_actual: 1200,
      completed_at: DateTime.utc_now(:second),
      capture_mode: :logged
    })
  end
end
