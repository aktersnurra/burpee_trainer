defmodule BurpeeTrainerWeb.HomeCoach do
  @moduledoc """
  The coach's part of Progress: this week's sessions and what is queued for the rest of it,
  the note Claude wrote, and the goals it proposed, waiting on the owner.
  """
  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.{Goals, Home, WeekWindow}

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

  # What is done this week, then what is queued for the rest of it.
  defp week_window(_scope, nil), do: []

  defp week_window(scope, slot) do
    week_end = Date.add(slot.week_start, 6)

    planned =
      for %{item: item, workout: workout} <- Home.planned(scope, slot.week_start),
          Date.compare(item.scheduled_on, week_end) != :gt do
        %{
          status: :planned,
          burpee_type: workout.burpee_type,
          scheduled_on: item.scheduled_on,
          duration_sec: duration_sec(workout)
        }
      end

    WeekWindow.this_week(scope) ++ Enum.sort_by(planned, & &1.scheduled_on, Date)
  end

  defp duration_sec(%{target_duration_sec: sec}), do: sec
  defp duration_sec(%{duration_sec: sec}), do: sec
end
