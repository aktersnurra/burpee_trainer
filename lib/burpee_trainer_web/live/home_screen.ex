defmodule BurpeeTrainerWeb.HomeScreen do
  @moduledoc "Home: the week, then the one thing `Home.State` says it shows."
  use BurpeeTrainerWeb, :html

  alias BurpeeTrainer.Home.State
  alias BurpeeTrainerWeb.{Fmt, HomeWorkoutComponents}

  defp state_tag({state, _}), do: state
  defp state_tag(state), do: state

  @doc "The Home screen: `HomeLive` calls it with its own assigns (see docs/ui.md)."
  def screen(assigns) do
    ~H"""
    <main id="home-page" class="page" data-home-state={state_tag(@home_state)}>
      <HomeWorkoutComponents.week_progress
        :if={@slot}
        slot={@slot}
        days={@home_facts.days}
        arrival={@home_arrival}
      />
      <%= case @home_state do %>
        <% {:resume, session} -> %>
          <section
            id="home-ready-recommendation"
            class="home-next"
            phx-hook="HomePendingSession"
            data-session-id={session.id}
            data-content-hash={session.content_hash}
          >
            <p id="home-session-state" class="home-quiet">In progress</p>
            <h1 class="home-title">
              {session.display_name_snapshot || Fmt.burpee_type(session.burpee_type)}
            </h1>
            <p class="home-total">
              {HomeWorkoutComponents.totals(
                session.duration_sec_planned,
                session.burpee_count_planned,
                session.burpee_type
              )}
            </p>
          </section>
        <% nil -> %>
          <section id="home-unavailable" class="home-next">
            <p role="status">{@home_error}</p>
            <a
              id="home-reload"
              href={~p"/"}
              class="home-text-action home-icon-action"
              aria-label="Reload Home"
              title="Reload Home"
            >
              <.icon name="hero-arrow-path" class="size-5" />
            </a>
          </section>
        <% {:done_today, _results} -> %>
          <section id="home-done-today" class="home-next home-next-bare">
            <h1 class="home-title">Done for today</h1>
            <p :if={State.unplanned?(@home_facts)} class="home-total">Nothing is planned next</p>
            <HomeWorkoutComponents.plan_week
              :if={State.unplanned?(@home_facts)}
              facts={@home_facts}
              coaches={@coaches}
            />
            <p
              :if={@home_upcoming && !State.unplanned?(@home_facts)}
              id="home-done-next"
              class="home-total"
            >
              Next is {@home_upcoming.workout.name} {HomeWorkoutComponents.day_in_sentence(
                @home_upcoming.item.scheduled_on,
                @slot.slot_date
              )}
            </p>
            <HomeWorkoutComponents.short_week
              :if={!State.unplanned?(@home_facts) && State.shortfall(@home_facts)}
              shortfall={State.shortfall(@home_facts)}
              coaches={@coaches}
            />
          </section>
        <% {:planned, _next} -> %>
          <HomeWorkoutComponents.workspace
            coaches={@coaches}
            expanded?={@expanded?}
            home_next={@home_next}
            shortfall={State.shortfall(@home_facts)}
            today={@slot.slot_date}
          />
        <% :unplanned -> %>
          <section id="home-unplanned" class="home-next home-next-bare">
            <h1 class="home-title">Nothing planned this week</h1>
            <HomeWorkoutComponents.plan_week facts={@home_facts} coaches={@coaches} />
          </section>
        <% :library -> %>
          <section id="home-nothing-planned" class="home-next home-next-bare">
            <h1 class="home-title">Nothing planned</h1>
            <p class="home-total">Choose a workout below, or ask your coach for one.</p>
          </section>
      <% end %>
    </main>
    """
  end
end
