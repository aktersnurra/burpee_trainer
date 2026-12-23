defmodule BurpeeTrainerWeb.HomeCoach do
  @moduledoc "The goals the coach proposed, waiting on the owner; Progress shows them."
  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.Goals

  def initialize(socket) do
    socket
    |> assign(coach_status: nil)
    |> stream_configure(:coach_goals, dom_id: &"home-coach-goal-#{&1.id}")
    |> refresh()
  end

  # Only goals waiting on the owner; active ones read in Progress's columns.
  def refresh(socket) do
    proposed =
      socket.assigns.current_scope |> Goals.list() |> Enum.filter(&(&1.status == :proposed))

    stream(socket, :coach_goals, proposed, reset: true)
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
end
