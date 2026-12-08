defmodule BurpeeTrainerWeb.HomeCoachComponents do
  @moduledoc """
  The coach on Home once today's training is done: the week's window, the note Claude
  wrote and the goals it proposed. The look back on Progress reads the same note.
  """

  use BurpeeTrainerWeb, :html

  attr(:summary, :any, required: true)
  attr(:field, :atom, default: :text, values: [:text, :review])

  @doc "The coach's note, or its look back."
  def summary_body(assigns) do
    ~H"""
    <span :if={@summary} class="coach-summary-text">{Map.fetch!(@summary, @field)}</span>
    """
  end

  attr(:current_scope, :map, required: true)
  attr(:coach_week, :list, required: true)
  attr(:arrived_at, :any, default: nil, doc: "when the session just saved was completed")
  attr(:progress_summary, :any, required: true)
  attr(:coach_status, :any, required: true)
  attr(:coach_goals, :any, required: true, doc: "the stream of proposed goals")

  # The coach is a section of Home, not a card: this week's window in Progress's rows, then
  # the note Claude left and the goals it proposed.
  def panel(assigns) do
    ~H"""
    <section id="home-coach-panel" class="home-coach-panel" aria-label="Coach">
      <.week_rows
        coach_week={@coach_week}
        timezone={@current_scope.user.timezone}
        arrived_at={@arrived_at}
      />
      <div :if={@progress_summary} class="coach-chat">
        <p id="home-coach-note" class="coach-exchange-coach coach-opener">
          <.summary_body summary={@progress_summary} />
        </p>
      </div>
      <.goals coach_goals={@coach_goals} />
      <p id="home-coach-status" role="status" class="coach-guidance-status">
        {@coach_status}
      </p>
    </section>
    """
  end

  attr(:coach_week, :list, required: true)
  attr(:timezone, :string, required: true)
  attr(:arrived_at, :any, default: nil)

  # This week as Progress's rows: what is done, then what is queued, muted. Arriving
  # from a save, that session's ✓ pops in.
  defp week_rows(assigns) do
    ~H"""
    <ol
      :if={@coach_week != []}
      id="home-coach-week"
      class="coach-week"
      aria-label="This week"
    >
      <li
        :for={{item, index} <- Enum.with_index(@coach_week)}
        id={"home-coach-week-#{index}"}
        class={["coach-week-item", "coach-week-#{item.status}"]}
        data-status={item.status}
      >
        <span class={["coach-week-type", "progress-key-#{series_class(item.burpee_type)}"]}>
          {BurpeeTrainerWeb.Fmt.burpee_type(item.burpee_type)}
        </span>
        <span class="coach-week-when">
          {week_when(item, @timezone)}
          <.icon
            :if={item.status == :done}
            name="hero-check"
            class={[
              "size-4 coach-week-done-mark",
              arrived?(item, @arrived_at) && "coach-week-done-mark-new"
            ]}
          />
          <span :if={item.status == :done} class="sr-only">done</span>
        </span>
      </li>
    </ol>
    """
  end

  attr(:coach_goals, :any, required: true)

  # Goals the coach proposed, waiting on the owner.
  defp goals(assigns) do
    ~H"""
    <div id="home-coach-goals" phx-update="stream">
      <div
        :for={{dom_id, goal} <- @coach_goals}
        id={dom_id}
        data-status={goal.status}
        class="history-coach-entry"
      >
        <p>{BurpeeTrainerWeb.Fmt.goal(goal)}</p>
        <button
          :if={goal.status == :proposed}
          id={"home-coach-goal-#{goal.id}-dismiss"}
          type="button"
          phx-click="coach_goal_dismiss"
          phx-value-id={goal.id}
          class="home-text-action home-icon-action"
          aria-label="Dismiss goal"
          title="Dismiss"
        >
          <.icon name="hero-x-mark" class="size-5" />
        </button>
        <button
          :if={goal.status == :proposed}
          id={"home-coach-goal-#{goal.id}-confirm"}
          type="button"
          phx-click="coach_goal_confirm"
          phx-value-id={goal.id}
          class="home-primary-action home-icon-action"
          aria-label="Confirm goal"
          title="Confirm"
        >
          <.icon name="hero-check" class="size-5" />
        </button>
      </div>
    </div>
    """
  end

  defp series_class(type), do: type |> Atom.to_string() |> String.replace("_", "-")

  defp arrived?(%{status: :done, completed_at: at}, %DateTime{} = arrived_at),
    do: DateTime.compare(at, arrived_at) == :eq

  defp arrived?(_item, _arrived_at), do: false

  # Done: the day it was done and its minutes. Planned: the day it is queued for.
  defp week_when(%{status: :done, completed_at: at, duration_sec: sec}, timezone) do
    day =
      case DateTime.shift_zone(at, timezone) do
        {:ok, local} -> Calendar.strftime(local, "%a")
        {:error, _} -> Calendar.strftime(at, "%a")
      end

    "#{day} · #{div(sec, 60)} min"
  end

  defp week_when(%{status: :planned, scheduled_on: date, duration_sec: sec}, _timezone),
    do: "#{Calendar.strftime(date, "%a")} · #{div(sec, 60)} min"
end
