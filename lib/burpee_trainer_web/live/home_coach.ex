defmodule BurpeeTrainerWeb.HomeCoach do
  @moduledoc """
  What the coach left on Home once today's training is done: this week's window, the note
  Claude wrote, and the goals it proposed, waiting on the owner.
  """
  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.{Goals, WeekWindow}

  def initialize(socket) do
    socket
    |> assign(coach_status: nil)
    |> stream_configure(:coach_goals, dom_id: &"home-coach-goal-#{&1.id}")
    |> refresh()
  end

  # Only goals waiting on the owner; active ones read on Progress.
  def refresh(socket) do
    scope = socket.assigns.current_scope
    proposed = scope |> Goals.list() |> Enum.filter(&(&1.status == :proposed))

    socket
    |> assign(coach_week: week_window(scope, socket.assigns[:slot]))
    |> stream(:coach_goals, proposed, reset: true)
  end

  def handle_event(event, %{"id" => raw}, socket)
      when event in ["coach_goal_confirm", "coach_goal_dismiss"] and is_binary(raw) do
    with {id, ""} <- Integer.parse(raw),
         {:ok, _} <-
           if(event == "coach_goal_confirm",
             do: Goals.confirm(socket.assigns.current_scope, id),
             else: Goals.dismiss(socket.assigns.current_scope, id)
           ) do
      {:noreply, socket |> assign(coach_status: nil) |> refresh()}
    else
      _ -> {:noreply, assign(socket, coach_status: "Goal not available.")}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # What is done this week and what is left of its target.
  defp week_window(_scope, nil), do: []
  defp week_window(scope, slot), do: WeekWindow.this_week(scope, slot.weekly_target_sec)
end
