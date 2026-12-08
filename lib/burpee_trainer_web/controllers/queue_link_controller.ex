defmodule BurpeeTrainerWeb.QueueLinkController do
  @moduledoc """
  Links the agent sends: `/w/today` and `/w/<queue id>` open the runner on that workout. A
  session already in progress is resumed instead; anything that cannot start opens Home.
  """
  use BurpeeTrainerWeb, :controller

  alias BurpeeTrainer.{Home, Queue, Workouts}
  alias BurpeeTrainerWeb.HomeLive

  def today(conn, _params) do
    scope = conn.assigns.current_scope

    with {:ok, facts} <- Home.facts(scope, DateTime.utc_now(:second)),
         {:planned, %{item: %{scheduled_on: date, id: id}}} <- Home.state(facts),
         true <- date == facts.slot.slot_date do
      start(conn, scope, id)
    else
      {:resume, session} -> redirect(conn, to: HomeLive.session_path(session))
      _ -> redirect(conn, to: ~p"/")
    end
  end

  def show(conn, %{"id" => raw}) do
    scope = conn.assigns.current_scope

    case {Workouts.current_started_session(scope), Integer.parse(raw)} do
      {%{} = session, _} -> redirect(conn, to: HomeLive.session_path(session))
      {nil, {id, ""}} -> start(conn, scope, id)
      _ -> redirect(conn, to: ~p"/")
    end
  end

  defp start(conn, scope, id) do
    case Queue.start(scope, id, Ecto.UUID.generate()) do
      {:ok, session} -> redirect(conn, to: HomeLive.session_path(session))
      {:error, _} -> redirect(conn, to: ~p"/")
    end
  end
end
