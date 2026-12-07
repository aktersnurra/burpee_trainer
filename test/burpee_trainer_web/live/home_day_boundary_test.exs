defmodule BurpeeTrainerWeb.HomeLiveDayBoundaryTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import BurpeeTrainer.Fixtures
  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveViewTest

  alias BurpeeTrainer.{Accounts, Repo, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Workouts.{WorkoutPlan, WorkoutSession}
  alias BurpeeTrainerWeb.HomeLive

  @tuesday ~U[2025-09-02 12:00:00Z]
  @wednesday ~U[2025-09-03 12:00:00Z]
  @monday ~U[2025-09-08 00:00:00Z]

  setup do
    user = user_fixture()
    {:ok, user} = Accounts.update_timezone(user, "Etc/UTC")
    %{user: user}
  end

  test "a day boundary moves Home from a trained day to the workout queued for the new day",
       %{user: user} do
    plan = plan_fixture(user)
    queue_fixture(user, plan, date: ~D[2025-09-03])
    complete(user, @tuesday, 1200)
    socket = mount_home(user, @tuesday)
    assert {:done_today, _} = socket.assigns.home_state
    refute present?(socket, "#home-action")

    refreshed = refresh(socket, @wednesday)
    assert {:planned, %{workout: %{id: id}}} = refreshed.assigns.home_state
    assert id == plan.id
    assert card_name(refreshed) == plan.name
    assert present?(refreshed, "#home-action")
  end

  test "persisted unfinished session remains Resume across today, week and Monday", %{user: user} do
    complete(user, @tuesday, 4800)
    socket = mount_home(user, @tuesday)
    plan = plan_fixture(user)
    {:ok, started} = Workouts.start_plan(Scope.for_user(user), plan.id, Ecto.UUID.generate())

    for now <- [@tuesday, @wednesday, @monday] do
      refreshed = refresh(socket, now)
      assert refreshed.assigns.started_session.id == started.id
      assert refreshed.assigns.home_next == nil

      assert present?(
               refreshed,
               "#resume-recommended-workout[phx-value-session-id='#{started.id}']"
             )

      refute present?(refreshed, "#home-action")
      assert Repo.reload!(started) == started
    end
  end

  test "invalid timezone has no fabricated slot, selection or writes and History can close", %{
    user: user
  } do
    user = %{user | timezone: "Invalid/Zone"}
    counts = counts()
    socket = mount_home(user, @tuesday)
    assert socket.assigns.slot == nil
    assert socket.assigns.home_next == nil
    assert socket.assigns.home_day_timer == nil
    assert present?(socket, "#home-progress-unavailable")
    assert present?(socket, "#home-history-toggle")
    assert present?(socket, "a#home-reload[href='/']")
    refute present?(socket, "#home-week-track, #home-action")
    {:noreply, opened} = workspace_screen(socket, :history)
    assert present?(opened, "#home-history-error")

    assert present?(
             opened,
             "#home-history-close[aria-label='Back to Home'][phx-click=close_history]"
           )

    refute present?(opened, "#home-history-toggle, #home-state-content")
    {:noreply, closing} = HomeLive.handle_event("close_history", %{}, opened)
    {:noreply, closed} = workspace_screen(%{closing | redirected: nil}, :home)
    refute closed.assigns.history_open?
    assert closed.assigns.home_error == socket.assigns.home_error
    assert counts() == counts
  end

  test "an opened session stays open across a boundary until it leaves the twelve weeks",
       %{user: user} do
    saved = complete(user, @tuesday, 4800)
    socket = mount_home(user, @tuesday)
    {:noreply, socket} = workspace_screen(socket, :history)

    {:noreply, socket} =
      HomeLive.handle_event("history_session", %{"id" => to_string(saved.id)}, socket)

    {:noreply, socket} = HomeLive.handle_event("history_confirm_delete", %{}, socket)
    parent = self()

    clock = fn ->
      send(parent, :clock_read)
      @wednesday
    end

    {:noreply, socket} =
      HomeLive.handle_info(
        {:home_day_boundary, 1},
        assign(socket, home_now: clock, home_day_generation: 1)
      )

    assert_received :clock_read
    refute_received :clock_read
    assert socket.assigns.history_selected_session.id == saved.id
    assert socket.assigns.history_confirm_delete?

    socket = refresh(socket, DateTime.add(@monday, 12 * 7 * 86_400))
    assert socket.assigns.history_selected_session == nil
    refute socket.assigns.history_confirm_delete?
    assert socket.assigns.history_empty?
    assert socket.assigns.history_open?
    assert Repo.reload!(saved) == saved
  end

  test "a stale generation leaves the socket unchanged", %{user: user} do
    socket = mount_home(user, @tuesday)
    assert {:noreply, ^socket} = HomeLive.handle_info({:home_day_boundary, -1}, socket)
  end

  test "connected scheduling cancels old timers and invalid timezone stops scheduling", %{
    user: user
  } do
    socket = mount_home(user, @tuesday, true)
    first = socket.assigns.home_day_timer
    on_exit(fn -> Process.cancel_timer(first) end)
    assert is_integer(Process.read_timer(first))
    refreshed = refresh(socket, @wednesday)
    second = refreshed.assigns.home_day_timer
    on_exit(fn -> Process.cancel_timer(second) end)
    assert Process.read_timer(first) == false
    assert is_integer(Process.read_timer(second))
    assert refreshed.assigns.home_day_generation == socket.assigns.home_day_generation + 1

    refreshed =
      refresh(
        assign(refreshed,
          current_scope: BurpeeTrainer.Accounts.Scope.for_user(%{user | timezone: "Invalid/Zone"})
        ),
        @wednesday
      )

    assert refreshed.assigns.home_day_timer == nil
    assert Process.read_timer(second) == false
    assert refreshed.assigns.slot == nil
  end

  defp mount_home(user, now, connected? \\ false) do
    socket = %Phoenix.LiveView.Socket{
      endpoint: BurpeeTrainerWeb.Endpoint,
      transport_pid: if(connected?, do: self()),
      private: %{lifecycle: %Phoenix.LiveView.Lifecycle{}, live_temp: %{}, connect_params: %{}},
      assigns: %{
        __changed__: %{},
        current_scope: BurpeeTrainer.Accounts.Scope.for_user(user),
        current_level: :level_1a,
        flash: %{},
        home_now: fn -> now end
      }
    }

    {:ok, socket} = HomeLive.mount(%{}, %{}, socket)
    socket
  end

  defp refresh(socket, now) do
    {:noreply, refreshed} =
      HomeLive.handle_info(
        {:home_day_boundary, socket.assigns.home_day_generation},
        assign(socket, home_now: fn -> now end)
      )

    refreshed
  end

  defp complete(user, at, seconds) do
    Repo.insert!(%WorkoutSession{
      user_id: user.id,
      state: :completed,
      source_kind: :manual,
      capture_mode: :logged,
      burpee_type: :six_count,
      completed_at: at,
      burpee_count_actual: 30,
      duration_sec_actual: seconds
    })
  end

  # Direct callbacks do not execute LiveView's after-render pruning lifecycle.
  defp card_name(socket) do
    render_component(&HomeLive.render/1, socket.assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#home-summary .home-workout-name")
    |> LazyHTML.text()
    |> String.trim()
  end

  defp counts,
    do: Enum.map([WorkoutPlan, WorkoutSession], &Repo.aggregate(&1, :count))

  defp present?(socket, selector) do
    render_component(&HomeLive.render/1, socket.assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.any?()
  end
end
