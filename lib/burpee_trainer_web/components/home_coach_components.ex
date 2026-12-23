defmodule BurpeeTrainerWeb.HomeCoachComponents do
  @moduledoc "What the coach left on Progress: its look back, and the goals it proposed."

  use BurpeeTrainerWeb, :html

  attr(:summary, :any, required: true, doc: "the coach's `Summary`, or nil")

  @doc "The coach's look back at the history, or its note when it wrote no look back."
  def look_back(assigns) do
    ~H"""
    <p :if={@summary} id="history-coach-summary" class="history-coach-summary">
      {@summary.review || @summary.text}
    </p>
    """
  end

  attr(:coach_goals, :any, required: true, doc: "the stream of proposed goals")
  attr(:coach_status, :any, required: true)

  def goals(assigns) do
    ~H"""
    <div id="home-coach-goals" phx-update="stream">
      <div :for={{dom_id, goal} <- @coach_goals} id={dom_id} class="history-goal">
        <p>{BurpeeTrainerWeb.Fmt.goal(goal)}</p>
        <button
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
          id={"home-coach-goal-#{goal.id}-confirm"}
          type="button"
          phx-click="coach_goal_confirm"
          phx-value-id={goal.id}
          class="home-text-action home-icon-action home-goal-confirm"
          aria-label="Confirm goal"
          title="Confirm"
        >
          <.icon name="hero-check" class="size-5" />
        </button>
      </div>
    </div>
    <p id="home-coach-status" role="status" class="home-quiet">{@coach_status}</p>
    """
  end
end
