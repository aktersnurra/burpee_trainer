defmodule BurpeeTrainerWeb.HomeScreen do
  @moduledoc "Home.State-driven card presentation and result field projection."
  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainerWeb.{Fmt, HomeWorkoutComponents}

  def assign_results(socket, results) do
    case results do
      %{} = results ->
        rows =
          if socket.assigns.slot.home_state == :done_today, do: results.today, else: results.week

        reps =
          Map.new([:six_count, :navy_seal], fn type ->
            {type,
             rows
             |> Enum.filter(&(&1.burpee_type == type))
             |> Enum.sum_by(&(&1.burpee_count_actual || 0))}
          end)

        latest_today = List.first(results.today)

        socket
        |> assign(
          result_today_session: latest_today,
          result_reps: reps
        )
        |> stream(:result_sessions, results.today, reset: true)

      nil ->
        socket
        |> assign(
          result_today_session: nil,
          result_reps: %{six_count: 0, navy_seal: 0}
        )
        |> stream(:result_sessions, [], reset: true)
    end
  end

  # The started workout's totals, as Home shows a workout's: minutes, then reps.
  defp resume_meta(session) do
    [
      session.duration_sec_planned &&
        HomeWorkoutComponents.duration_label(session.duration_sec_planned),
      session.burpee_count_planned && "#{session.burpee_count_planned} reps"
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join(" · ")
  end

  defp state_tag({state, _}), do: state
  defp state_tag(state), do: state

  defp ask_url(session) do
    which = if session, do: " (session #{session.id} in the burpee trainer)", else: ""

    "https://claude.ai/new?" <>
      URI.encode_query(%{
        "q" =>
          "Review today's burpee session#{which}. How did it go against the plan, " <>
            "where did I fade, and what does that mean for my next workout?"
      })
  end

  @doc "The Home screen: `HomeLive` calls it with its own assigns (see docs/ui.md)."
  def screen(assigns) do
    ~H"""
    <main
      id="home-page"
      data-home-state={state_tag(@home_state)}
      class="mx-auto w-full max-w-3xl px-5 py-10 sm:px-8 sm:py-16"
    >
      <%!-- The whole screen takes the swipe right to swap the workout; the drawer's button stays
           for anyone who cannot swipe. --%>
      <div
        id="home-gestures"
        class="adaptive-home"
        phx-hook="HomeGestures"
        data-chooser-open={to_string(@chooser_open?)}
      >
        <div id="home-progress-history" class="relative min-h-11">
          <%= if @slot do %>
            <HomeWorkoutComponents.week_progress slot={@slot} arrival={@home_arrival} />
          <% else %>
            <p id="home-progress-unavailable">Weekly progress unavailable</p>
          <% end %>
          <.link
            id="home-history-toggle"
            data-primary-action={@home_primary_action == :insights && "insights"}
            patch={~p"/progress"}
            data-vt="forward"
            class="absolute inset-0 min-h-11 rounded-sm focus-visible:outline-2 focus-visible:outline-offset-4"
            aria-label="Open Progress"
            phx-mounted={
              @home_focus_from == :history && Phoenix.LiveView.JS.focus(to: "#home-history-toggle")
            }
          >
            <span class="sr-only">View training history</span>
          </.link>
        </div>
        <div id="home-state-content">
          <%= case @home_state do %>
            <% {:resume, _session} -> %>
              <section
                id="home-ready-recommendation"
                class="home-result home-resume"
                phx-hook="HomePendingSession"
                data-session-id={@started_session.id}
                data-content-hash={@started_session.content_hash}
              >
                <%!-- Laid out like the workout and the result: title, one line of what it is,
                     its state, then the one action. --%>
                <h1 class="home-state-heading">
                  {@started_session.display_name_snapshot ||
                    Fmt.burpee_type(@started_session.burpee_type)}
                </h1>
                <p class="home-result-meta home-resume-meta">{resume_meta(@started_session)}</p>
                <p id="home-session-state" class="home-result-status">In progress</p>
                <div class="home-resume-actions">
                  <HomeWorkoutComponents.start_choice
                    choice="camera"
                    pressed={@start_choices["camera"]}
                  />
                  <button
                    id="resume-recommended-workout"
                    data-primary-action="resume"
                    type="button"
                    phx-click="resume_recommendation"
                    phx-value-session-id={@started_session.id}
                    class="home-primary-action home-play-action"
                  >
                    <.icon name="hero-play-solid" class="size-6" />
                    <%!-- Named for screen readers; the hook says "Review & save" for a draft. --%>
                    <span id="home-resume-action-label" class="sr-only">Resume</span>
                  </button>
                  <HomeWorkoutComponents.start_choice
                    choice="warmup"
                    pressed={@start_choices["warmup"]}
                  />
                </div>
              </section>
            <% nil -> %>
              <section id="home-unavailable" class="home-result">
                <p role="status">{@home_error}</p>
                <a
                  id="home-reload"
                  href={~p"/"}
                  class="home-text-action home-icon-action mt-4"
                  aria-label="Reload Home"
                  title="Reload Home"
                >
                  <.icon name="hero-arrow-path" class="size-5" />
                </a>
              </section>
            <% {:done_today, _results} -> %>
              <%!-- The app keeps no analytics: how it went is the coach's to say. The link opens
                   Claude on a new chat with the question already typed. --%>
              <section id="home-done-today" class="home-result">
                <p class="home-next-day">Today</p>
                <h1 class="home-state-heading">Done for today</h1>
                <a
                  id="home-ask-agent"
                  href={ask_url(@result_today_session)}
                  target="_blank"
                  rel="noopener"
                  class="home-ask-agent"
                >
                  <img
                    src={~p"/images/agents/claude.png"}
                    alt=""
                    width="24"
                    height="24"
                    class="home-agent-icon"
                  /> Ask Claude how it went <.icon name="hero-arrow-up-right" class="size-4" />
                </a>
                <p :if={@home_upcoming} id="home-done-next" class="home-done-next">
                  <span class="home-done-next-label">Next</span>
                  {HomeWorkoutComponents.day_name(
                    @home_upcoming.item.scheduled_on,
                    @slot.slot_date
                  )}, {HomeWorkoutComponents.workout_name(@home_upcoming.workout)}
                </p>
              </section>
            <% {:planned, _next} -> %>
              <HomeWorkoutComponents.workspace
                expanded?={@expanded?}
                start_choices={@start_choices}
                start_client_session_id={@start_client_session_id}
                inspection_rows={@inspection_rows}
                expanded_groups={@expanded_groups}
                local_error={@local_error}
                chooser_open?={@chooser_open?}
                flash={@flash}
                active_tab={@active_tab}
                filters_open?={@filters_open?}
                filters={@filters}
                current_level={@current_level}
                alternatives_empty?={@alternatives_empty?}
                alternatives_filtered_out?={@alternatives_filtered_out?}
                alternatives={@streams.alternatives}
                home_next={@home_next}
                catch_up={BurpeeTrainer.Home.State.catch_up(@home_facts)}
                today={@slot.slot_date}
              />
            <% :library -> %>
              <HomeWorkoutComponents.choose
                local_error={@local_error}
                chooser_open?={@chooser_open?}
                flash={@flash}
                active_tab={@active_tab}
                filters_open?={@filters_open?}
                filters={@filters}
                current_level={@current_level}
                alternatives_empty?={@alternatives_empty?}
                alternatives_filtered_out?={@alternatives_filtered_out?}
                alternatives={@streams.alternatives}
              />
          <% end %>
        </div>
      </div>
    </main>
    """
  end
end
