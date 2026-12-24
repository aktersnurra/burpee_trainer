defmodule BurpeeTrainerWeb.HomeLive do
  @moduledoc "Home: the next workout in the queue, or the library; and Progress."

  use BurpeeTrainerWeb, :live_view

  alias BurpeeTrainer.{Home, Queue, Workouts}
  alias BurpeeTrainer.Coach.Summary
  alias BurpeeTrainer.Accounts
  alias BurpeeTrainer.Workouts.WorkoutSession

  alias BurpeeTrainerWeb.{
    HomeScreen,
    HomeChooser,
    HomeWorkoutComponents,
    HomeWorkspace,
    NavBar,
    HomeCoach,
    HistoryScreen,
    HomeArrival,
    HomeDayBoundary,
    StartChoices
  }

  # How long the arrival from a save plays before the address loses the save.
  @arrival_ms 1_500

  @impl true
  def mount(_params, session, socket) do
    cond do
      not connected?(socket) ->
        mount_home(socket, session["start_choices"])

      # A tab left open across a deploy joins the new server still holding the old page's
      # stylesheet and script, and would draw the new markup with them: load the page again.
      static_changed?(socket) ->
        path = if socket.assigns.live_action == :history, do: ~p"/progress", else: ~p"/"
        {:ok, redirect(socket, to: path)}

      true ->
        mount_home(socket, StartChoices.from_connect_params(get_connect_params(socket)))
    end
  end

  defp mount_home(socket, start_choices) do
    # The device's start choices: from the page load's cookies, then from every join's own read.
    socket =
      socket
      |> assign(:start_client_session_id, Ecto.UUID.generate())
      |> assign(:start_choices, start_choices)
      |> assign_new(:home_now, fn -> fn -> DateTime.utc_now(:second) end end)
      |> assign(
        home_day_timer: nil,
        home_day_generation: 0,
        workspace_screen: :home,
        home_arrival: nil,
        flame_arrival: nil
      )
      |> assign_home()
      |> HomeWorkspace.assign_workspace()
      |> HistoryScreen.initialize()
      |> HomeCoach.initialize()
      |> assign(history_open?: false)
      |> schedule_home_day()
      |> assign_coach_note()

    {:ok, socket}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    screen = socket.assigns[:live_action] || :home
    previous = socket.assigns.workspace_screen

    {:noreply, socket |> open_screen(screen, previous) |> arrive(screen, previous, params)}
  end

  # Arriving from a save (`/?saved=<id>`, see `HomeArrival`): it plays on Home once, then the
  # address loses the save so a reload does not play it again. A save that met the week's target
  # keeps its flame for the first Progress opened after it, and leaving that Progress spends it.
  defp arrive(socket, :home, _previous, %{"saved" => saved}) do
    case HomeArrival.from_save(socket.assigns.current_scope, socket.assigns[:slot], saved) do
      nil ->
        assign(socket, home_arrival: nil)

      arrival ->
        if connected?(socket), do: Process.send_after(self(), :home_arrival_played, @arrival_ms)

        assign(socket,
          home_arrival: arrival,
          flame_arrival:
            if(arrival.target_met?, do: arrival.week_start, else: socket.assigns.flame_arrival)
        )
    end
  end

  defp arrive(socket, :history, _previous, _params) do
    if socket.assigns.flame_arrival && connected?(socket),
      do: Process.send_after(self(), :flame_arrival_played, @arrival_ms)

    assign(socket, home_arrival: nil)
  end

  defp arrive(socket, _screen, :history, _params),
    do: assign(socket, home_arrival: nil, flame_arrival: nil)

  defp arrive(socket, _screen, _previous, _params), do: assign(socket, home_arrival: nil)

  defp open_screen(socket, screen, previous) do
    socket =
      assign(socket,
        workspace_screen: screen,
        history_open?: screen == :history,
        chooser_open?: false,
        plan_day: nil
      )

    case screen do
      :history ->
        HistoryScreen.open(socket)

      :home when previous != :home ->
        HomeChooser.refresh_alternatives(socket)

      :home ->
        socket
    end
  end

  @impl true
  def handle_info(:home_arrival_played, socket) do
    if socket.assigns.home_arrival && socket.assigns.workspace_screen == :home,
      do: {:noreply, push_patch(socket, to: ~p"/", replace: true)},
      else: {:noreply, socket}
  end

  def handle_info(:flame_arrival_played, socket),
    do: {:noreply, assign(socket, flame_arrival: nil)}

  def handle_info({:coach_summary, summary}, socket),
    do: {:noreply, assign(socket, progress_summary: claude_note(summary))}

  def handle_info(:home_changed, socket) do
    socket = refresh_home_facts(socket, socket.assigns.home_now.())

    socket =
      if socket.assigns.chooser_open?,
        do: HomeChooser.refresh_alternatives(socket),
        else: socket

    {:noreply, HomeCoach.refresh(socket)}
  end

  def handle_info({:home_day_boundary, generation}, socket) do
    if generation == socket.assigns.home_day_generation do
      now = socket.assigns.home_now.()

      {:noreply, socket |> refresh_home_facts(now) |> schedule_home_day()}
    else
      {:noreply, socket}
    end
  end

  defp schedule_home_day(socket) do
    a = socket.assigns
    if a.home_day_timer, do: Process.cancel_timer(a.home_day_timer)
    generation = a.home_day_generation + 1

    timer =
      if connected?(socket) do
        case HomeDayBoundary.delay_ms(a.current_scope.user, a.home_snapshot_now) do
          {:ok, delay} -> Process.send_after(self(), {:home_day_boundary, generation}, delay)
          {:error, :invalid_timezone} -> nil
        end
      end

    assign(socket, home_day_timer: timer, home_day_generation: generation)
  end

  defp refresh_home_facts(socket, now) do
    socket |> assign_home(now) |> HomeWorkspace.refresh_projection() |> refresh_history_at(now)
  end

  defp refresh_history_at(socket, now) do
    if socket.assigns.workspace_screen == :history,
      do: HistoryScreen.refresh(socket, now),
      else: socket
  end

  # A start toggle changed on the device (it remembers it); Home renders it so from now on.
  @impl true
  def handle_event("start_choice", %{"choice" => choice, "pressed" => pressed}, socket) do
    choices = StartChoices.put(socket.assigns.start_choices, choice, pressed)
    # The account remembers the last choice too: the workout card in Claude starts from it.
    :ok = Accounts.remember_start_choices(socket.assigns.current_scope, choices)
    {:noreply, assign(socket, start_choices: choices)}
  end

  # The owner picks which connected coach Home's links open.
  def handle_event("set_coach", %{"coach" => raw}, socket) do
    scope = socket.assigns.current_scope

    with {:ok, provider} <- BurpeeTrainer.Coach.Provider.parse(raw),
         :ok <- Accounts.set_default_coach(scope, provider) do
      {:noreply, assign(socket, coaches: Accounts.coaches(scope))}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event(event, params, socket)
      when event in [
             "history_session",
             "history_toggle_type",
             "history_close_session",
             "history_confirm_delete",
             "history_cancel_delete",
             "history_delete_session"
           ] do
    if socket.assigns.workspace_screen == :history do
      {:noreply, updated} = HistoryScreen.handle_event(event, params, socket)

      updated =
        if event == "history_delete_session" and socket.assigns.history_confirm_delete? and
             not is_nil(socket.assigns.history_selected_session) and
             is_nil(updated.assigns.history_selected_session) and
             is_nil(updated.assigns.history_error),
           do: refresh_home_facts(updated, updated.assigns.home_now.()),
           else: updated

      {:noreply, updated}
    else
      {:noreply, socket}
    end
  end

  def handle_event(event, params, socket)
      when event in ["coach_goal_confirm", "coach_goal_dismiss"] do
    if socket.assigns.workspace_screen == :history,
      do: HomeCoach.handle_event(event, params, socket),
      else: {:noreply, socket}
  end

  def handle_event(event, params, %{assigns: %{home_state: state}} = socket)
      when event in [
             "close_chooser",
             "open_chooser",
             "select_alternative",
             "plan_week",
             "plan_day",
             "plan_workout",
             "tab",
             "toggle_filters",
             "filter",
             "reset_filters"
           ] do
    if pickable?(state),
      do: HomeChooser.handle_event(event, params, socket),
      else: {:noreply, socket}
  end

  # Every open Home reads the week again, this one included.
  def handle_event("accept_short_week", _, %{assigns: %{slot: %{week_start: week}}} = socket) do
    :ok = Accounts.accept_short_week(socket.assigns.current_scope, week)
    :ok = Home.broadcast_changed(socket.assigns.current_scope)
    {:noreply, socket}
  end

  def handle_event("toggle_summary", _, socket),
    do: {:noreply, assign(socket, expanded?: not socket.assigns.expanded?)}

  def handle_event("start_workout", %{"client_session_id" => token}, socket) do
    a = socket.assigns

    if a.home_next && token == a.start_client_session_id do
      start_result(socket, Queue.start(a.current_scope, a.home_next.item.id, token))
    else
      {:noreply, socket}
    end
  end

  def handle_event("resume_recommendation", %{"session-id" => session_id}, socket) do
    with {session_id, ""} <- Integer.parse(session_id),
         {:ok, session} <- Workouts.resume_session(socket.assigns.current_scope, session_id) do
      {:noreply, push_navigate(socket, to: session_path(session))}
    else
      _error ->
        {:noreply,
         socket
         |> assign_home()
         |> HomeWorkspace.assign_workspace()
         |> assign(local_error: "That session cannot be resumed.")}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The note Claude left for the athlete; Claude's next one arrives as a broadcast.
  defp assign_coach_note(socket) do
    scope = socket.assigns.current_scope

    if connected?(socket) do
      Home.subscribe(scope)
      Summary.subscribe(scope)
    end

    assign(socket, progress_summary: claude_note(Summary.get(scope)))
  end

  # Only Claude writes the note now; one the app's retired coach wrote is no longer shown.
  defp claude_note(%Summary{source: :claude} = summary), do: summary
  defp claude_note(_summary), do: nil

  def start_result(socket, {:ok, session}),
    do: {:noreply, push_navigate(socket, to: session_path(session))}

  def start_result(socket, _),
    do:
      {:noreply,
       assign(socket,
         local_error: "This workout changed or is no longer available. Reopen Home."
       )}

  def assign_home(socket), do: assign_home(socket, socket.assigns.home_now.())

  def assign_home(socket, now) do
    socket =
      assign(socket,
        home_snapshot_now: now,
        coaches: Accounts.coaches(socket.assigns.current_scope)
      )

    case Home.facts(socket.assigns.current_scope, now) do
      {:ok, facts} ->
        state = Home.state(facts)

        assign(socket,
          home_facts: facts,
          home_state: state,
          slot: facts.slot,
          started_session: facts.started_session,
          home_upcoming: upcoming(socket.assigns.current_scope, state, facts.slot.slot_date),
          home_error: nil
        )

      {:error, :invalid_timezone} ->
        assign(socket,
          home_facts: nil,
          home_state: nil,
          slot: nil,
          started_session: nil,
          home_upcoming: nil,
          history_available?: false,
          home_error: "Weekly progress is unavailable because your timezone could not be read."
        )
    end
  end

  # What a trained day shows as next: the first item planned for a later day, whatever is
  # still planned for today.
  defp upcoming(scope, {:done_today, _results}, today) do
    scope
    |> Home.planned(today)
    |> Enum.find(&(Date.compare(&1.item.scheduled_on, today) == :gt))
  end

  defp upcoming(_scope, _state, _today), do: nil

  def session_path(%WorkoutSession{source_kind: :video, workout_video_id: video_id, id: id}),
    do: ~p"/videos/#{video_id}/session/#{id}"

  def session_path(%WorkoutSession{id: id}), do: ~p"/session/#{id}"

  # Each screen is this view's own template, kept in its module: it is called with the view's
  # assigns, not as a component, so its change tracking is the view's (see docs/ui.md).
  defp screen(%{workspace_screen: :history} = assigns), do: HistoryScreen.screen(assigns)
  defp screen(%{workspace_screen: :home} = assigns), do: HomeScreen.screen(assigns)

  # A session in progress is finished before another workout is picked.
  defp pickable?({:resume, _session}), do: false
  defp pickable?(state), do: not is_nil(state)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_level={@current_level}
      current_page={@workspace_screen}
      flash?={false}
    >
      {screen(assigns)}
      <HomeWorkoutComponents.chooser
        chooser_open?={@chooser_open?}
        active_tab={@active_tab}
        filters_open?={@filters_open?}
        filters={@filters}
        current_level={@current_level}
        alternatives_empty?={@alternatives_empty?}
        alternatives_filtered_out?={@alternatives_filtered_out?}
        alternatives={@streams.alternatives}
        current_plan_id={@home_next && @home_next.workout.id}
        plan_day={@plan_day}
        facts={@home_facts}
      />
      <NavBar.nav_bar
        screen={@workspace_screen}
        home_state={@home_state}
        today={@slot && @slot.slot_date}
        chooser_open?={@chooser_open?}
        start_choices={@start_choices}
        start_client_session_id={@start_client_session_id}
        coaches={@coaches}
        message={@local_error}
      />
    </Layouts.app>
    """
  end
end
