defmodule BurpeeTrainerWeb.HomeLive do
  @moduledoc "Present-tense home surface for the current deterministic recommendation."

  use BurpeeTrainerWeb, :live_view

  alias BurpeeTrainer.{Home, Repo, Workouts}
  alias BurpeeTrainer.Coach.{Policy, Summary}
  alias BurpeeTrainer.Workouts.{Inspection, WorkoutSession}

  alias BurpeeTrainerWeb.{
    HomeScreen,
    HomeChooser,
    HomeWorkspace,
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
    # The device's start choices: from the page load's cookies, then from every join's own read.
    start_choices =
      if connected?(socket),
        do: StartChoices.from_connect_params(get_connect_params(socket)),
        else: session["start_choices"]

    socket =
      socket
      |> assign(:start_client_session_id, Ecto.UUID.generate())
      |> assign(:start_choices, start_choices)
      |> assign_new(:home_now, fn -> fn -> DateTime.utc_now(:second) end end)
      |> assign(
        home_day_timer: nil,
        home_day_generation: 0,
        workspace_screen: :home,
        home_focus_from: nil,
        home_arrival: nil,
        flame_arrival: nil
      )
      |> stream_configure(:result_sessions, dom_id: &"home-result-session-#{&1.id}")
      |> stream(:result_sessions, [])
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
        home_focus_from: if(screen == :home and previous != :home, do: previous)
      )

    case screen do
      :history ->
        HistoryScreen.open(socket)

      :home when previous != :home ->
        if socket.assigns.home_state == :choose or not is_nil(socket.assigns.home_selection),
          do: HomeChooser.refresh_alternatives(socket),
          else: socket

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
      if socket.assigns.chooser_open? and not is_nil(socket.assigns.home_selection),
        do: HomeChooser.refresh_alternatives(socket),
        else: socket

    {:noreply, socket}
  end

  def handle_info({:home_day_boundary, generation}, socket) do
    if generation == socket.assigns.home_day_generation do
      now = socket.assigns.home_now.()

      {:noreply, socket |> refresh_at_boundary(now) |> schedule_home_day()}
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

  defp refresh_at_boundary(socket, now) do
    a = socket.assigns

    case Policy.required_slot(a.current_scope, now) do
      {:error, _} ->
        # The loader's genuine timezone error path cannot initialize a selection.
        refresh_home_facts(socket, now)

      {:ok, fresh_slot} ->
        previous_state = a.slot && a.slot.home_state

        if previous_state in [:done_today, :week_complete] and
             fresh_slot.home_state == :workout_needed and is_nil(a.home_selection) and
             is_nil(Workouts.current_started_session(a.current_scope)) do
          updated = initialize_transition_selection(socket, previous_state, fresh_slot, now)

          if updated.assigns.home_selection,
            do: refresh_home_facts(updated, now),
            else: refresh_history_at(updated, now)
        else
          refresh_home_facts(socket, now)
        end
    end
  end

  # Deletion can return a completion-only mount to a workout-needed slot. Initialize
  # only an absent workspace; never replace an existing selection.

  defp restore_workspace_after_history_delete(socket) do
    socket = refresh_home_facts(socket, socket.assigns.home_now.())
    a = socket.assigns

    if match?(%{home_state: :workout_needed}, a.slot) and is_nil(a.home_selection) and
         is_nil(a.started_session),
       do: HomeWorkspace.assign_workspace(socket),
       else: socket
  end

  # Day-boundary refresh write exception: initialize the existing deterministic fallback
  # after a completion state expires.

  defp initialize_transition_selection(socket, previous_state, fresh_slot, now) do
    a = socket.assigns

    if previous_state in [:done_today, :week_complete] and
         fresh_slot.home_state == :workout_needed and
         is_nil(a.home_selection) and is_nil(a.started_session) do
      result =
        Repo.immediate_transaction(fn ->
          with {:ok, %{home_state: :workout_needed} = fresh_slot} <-
                 Policy.required_slot(a.current_scope, a.home_now.()),
               nil <- Workouts.current_started_session(a.current_scope) do
            case Workouts.ensure_home_selection(a.current_scope, fresh_slot) do
              {:ok, selected} -> {:selected, fresh_slot, selected}
              {:error, _} -> Repo.rollback({:home_refresh_unavailable, :missing_selection})
            end
          else
            _ -> Repo.rollback(:home_refresh_unavailable)
          end
        end)

      case result do
        {:ok, {:selected, slot, selected}} ->
          socket
          |> assign(
            slot: slot,
            home_selection: selected,
            inspection_rows: Inspection.rows(selected.plan),
            local_error: nil
          )
          |> HomeChooser.refresh_alternatives()

        {:error, {:home_refresh_unavailable, :missing_selection}} ->
          # An actual failed fallback rolls back before the loader derives :choose.
          socket
          |> assign_home(now)
          |> HomeChooser.refresh_alternatives()
          |> assign(local_error: "The next workout is unavailable. Reload Home to try again.")

        {:error, _} ->
          assign(socket,
            local_error: "The next workout is unavailable. Reload Home to try again."
          )
      end
    else
      socket
    end
  end

  # A start toggle changed on the device (it remembers it); Home renders it so from now on.
  @impl true
  def handle_event("start_choice", %{"choice" => choice, "pressed" => pressed}, socket),
    do:
      {:noreply,
       assign(socket,
         start_choices: StartChoices.put(socket.assigns.start_choices, choice, pressed)
       )}

  def handle_event(event, params, socket)
      when event in [
             "close_history",
             "history_session",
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
           do: restore_workspace_after_history_delete(updated),
           else: updated

      {:noreply, updated}
    else
      {:noreply, socket}
    end
  end

  def handle_event(event, params, socket)
      when event in ["coach_goal_confirm", "coach_goal_dismiss"] do
    if socket.assigns.workspace_screen == :home,
      do: HomeCoach.handle_event(event, params, socket),
      else: {:noreply, socket}
  end

  def handle_event(_event, _params, %{assigns: %{workspace_screen: screen}} = socket)
      when screen != :home, do: {:noreply, socket}

  def handle_event(
        event,
        params,
        %{assigns: %{home_selection: nil, home_state: :choose}} = socket
      )
      when event in [
             "open_chooser",
             "close_chooser",
             "tab",
             "select_alternative",
             "delete_workout",
             "toggle_filters",
             "filter",
             "reset_filters"
           ] do
    HomeChooser.handle_event(event, params, socket)
  end

  def handle_event(event, _params, %{assigns: %{home_selection: nil}} = socket)
      when event != "resume_recommendation",
      do: {:noreply, socket}

  def handle_event(event, params, socket)
      when event in [
             "close_chooser",
             "delete_workout",
             "open_chooser",
             "select_alternative",
             "tab",
             "toggle_filters",
             "filter",
             "reset_filters",
             "toggle_group"
           ] do
    HomeChooser.handle_event(event, params, socket)
  end

  def handle_event("toggle_summary", _, socket),
    do: {:noreply, assign(socket, expanded?: not socket.assigns.expanded?)}

  def handle_event("start_workout", %{"client_session_id" => token}, socket) do
    a = socket.assigns

    if a.home_selection && token == a.start_client_session_id do
      start_result(socket, Workouts.start_home_workout(a.current_scope, a.home_selection, token))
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
         |> put_flash(:error, "That session cannot be resumed.")
         |> assign_home()
         |> HomeWorkspace.assign_workspace()}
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
    socket = assign(socket, home_snapshot_now: now)

    case Home.facts(socket.assigns.current_scope, now) do
      {:ok, facts} ->
        state = Home.state(facts)

        socket
        |> assign(
          home_facts: facts,
          home_state: state,
          home_primary_action: BurpeeTrainer.Home.State.primary_action(state),
          slot: facts.slot,
          started_session: facts.started_session,
          home_error: nil
        )
        |> HomeScreen.assign_results(facts.results)

      {:error, :invalid_timezone} ->
        socket
        |> assign(
          home_facts: nil,
          home_state: nil,
          home_primary_action: nil,
          slot: nil,
          started_session: nil,
          history_available?: false,
          home_error: "Weekly progress is unavailable because your timezone could not be read."
        )
        |> HomeScreen.assign_results(nil)
    end
  end

  def session_path(%WorkoutSession{source_kind: :video, workout_video_id: video_id, id: id}),
    do: ~p"/videos/#{video_id}/session/#{id}"

  def session_path(%WorkoutSession{id: id}), do: ~p"/session/#{id}"

  # Each screen is this view's own template, kept in its module: it is called with the view's
  # assigns, not as a component, so its change tracking is the view's (see docs/ui.md).
  defp screen(%{workspace_screen: :history} = assigns), do: HistoryScreen.screen(assigns)
  defp screen(%{workspace_screen: :home} = assigns), do: HomeScreen.screen(assigns)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={@current_scope}
      current_level={@current_level}
      current_page={@workspace_screen}
      navigation?={false}
      flash?={false}
    >
      {screen(assigns)}
    </Layouts.app>
    """
  end
end
