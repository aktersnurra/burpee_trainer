defmodule BurpeeTrainerWeb.QueueLinkController do
  @moduledoc """
  Links the agent sends: `/w/today` (the workout Home shows, unless it is a later day's) and
  `/w/<queue id>` open the runner on that workout. A
  session already in progress is resumed instead; anything that cannot start opens Home.
  The runner opened this way waits for a tap on play (`?wait=1`).
  A link that says how to start (`?camera=1&warmup=0`, as the workout card writes it) sets
  this device's start choices first, and the account remembers them.
  """
  use BurpeeTrainerWeb, :controller

  alias BurpeeTrainer.{Accounts, Home, Queue, Workouts}
  alias BurpeeTrainerWeb.{HomeLive, StartChoices}

  def today(conn, params) do
    scope = conn.assigns.current_scope
    conn = start_choices(conn, scope, params)

    with {:ok, facts} <- Home.facts(scope, DateTime.utc_now(:second)),
         {:planned, %{item: %{scheduled_on: date, id: id}}} <- Home.state(facts),
         true <- Date.compare(date, facts.slot.slot_date) != :gt do
      start(conn, scope, id)
    else
      {:resume, session} -> open(conn, session)
      _ -> redirect(conn, to: ~p"/")
    end
  end

  def show(conn, %{"id" => raw} = params) do
    scope = conn.assigns.current_scope
    conn = start_choices(conn, scope, params)

    case {Workouts.current_started_session(scope), Integer.parse(raw)} do
      {%{} = session, _} -> open(conn, session)
      {nil, {id, ""}} -> start(conn, scope, id)
      _ -> redirect(conn, to: ~p"/")
    end
  end

  # Nobody pressed play on the runner's own page yet, so a workout waits there for a tap
  # instead of counting in while the page opens. A video starts on a tap as it is.
  defp open(conn, %{source_kind: :plan} = session),
    do: redirect(conn, to: HomeLive.session_path(session) <> "?wait=1")

  defp open(conn, session), do: redirect(conn, to: HomeLive.session_path(session))

  defp start_choices(conn, scope, params) do
    case StartChoices.from_link_params(params) do
      {:ok, choices} ->
        :ok = Accounts.remember_start_choices(scope, choices)
        StartChoices.put_cookies(conn, choices)

      :none ->
        conn
    end
  end

  defp start(conn, scope, id) do
    case Queue.start(scope, id, Ecto.UUID.generate()) do
      {:ok, session} -> open(conn, session)
      {:error, _} -> redirect(conn, to: ~p"/")
    end
  end
end
