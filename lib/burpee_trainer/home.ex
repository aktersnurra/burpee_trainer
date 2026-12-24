defmodule BurpeeTrainer.Home do
  @moduledoc "What Home shows: load facts once, derive one state purely."

  alias BurpeeTrainer.{Accounts, History, Queue, Repo, UserTime, WeekWindow, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Policy
  alias BurpeeTrainer.Home.{Facts, Next, State}
  alias BurpeeTrainer.Workouts.WorkoutVideo

  @doc "Listen for completed background work that changes Home's persisted facts."
  @spec subscribe(Scope.t()) :: :ok | {:error, term()}
  def subscribe(%Scope{user: %{id: id}}),
    do: Phoenix.PubSub.subscribe(BurpeeTrainer.PubSub, "home:#{id}")

  @doc "Notify open Home screens after the new facts have been committed."
  @spec broadcast_changed(Scope.t()) :: :ok | {:error, term()}
  def broadcast_changed(%Scope{user: %{id: id}}),
    do: Phoenix.PubSub.broadcast(BurpeeTrainer.PubSub, "home:#{id}", :home_changed)

  @spec facts(Scope.t(), DateTime.t()) :: {:ok, Facts.t()} | {:error, :invalid_timezone}
  def facts(%Scope{} = scope, %DateTime{} = now) do
    with {:ok, slot} <- Policy.required_slot(scope, now),
         {:ok, results} <- History.results(scope, now) do
      started = Workouts.current_started_session(scope)
      :ok = move_missed(scope, slot, started)
      planned = planned(scope, slot.week_start)

      {:ok,
       %Facts{
         slot: slot,
         started_session: started,
         next: List.first(planned),
         again:
           Enum.find(
             planned,
             &(&1.item.source == :manual and &1.item.scheduled_on == slot.slot_date)
           ),
         days: WeekWindow.days(slot.week_start, trained(results.week, scope), minutes(planned)),
         short_week_accepted?: Accounts.short_week_accepted?(scope, slot.week_start),
         results: results
       }}
    else
      {:error, _reason} -> {:error, :invalid_timezone}
    end
  end

  @doc """
  Moves this week's missed workouts to the days left (`Queue.move_missed/3`), as `facts/2`
  does before it reads the queue. Whatever else reads the queue calls it first. Without a
  readable timezone no day is known to be over, and nothing moves.
  """
  @spec move_missed(Scope.t(), DateTime.t()) :: :ok
  def move_missed(%Scope{} = scope, %DateTime{} = now) do
    case Policy.required_slot(scope, now) do
      {:ok, slot} -> move_missed(scope, slot, Workouts.current_started_session(scope))
      {:error, _} -> :ok
    end
  end

  # A session in progress may be the missed day's own, finished and not saved yet: the queue
  # waits until it is settled.
  defp move_missed(_scope, _slot, %{} = _started), do: :ok

  defp move_missed(scope, %{slot_date: today, home_state: :done_today}, nil),
    do: Queue.move_missed(scope, today, Date.add(today, 1))

  defp move_missed(scope, %{slot_date: today}, nil), do: Queue.move_missed(scope, today, today)

  defp trained(sessions, %Scope{user: user}) do
    for session <- sessions,
        {:ok, date} <- [UserTime.local_date(session.completed_at, user.timezone)],
        do: date
  end

  # Home offers one workout a day, the first of the day's, so that is what the day holds: after
  # a pick by hand the coach's still waits behind it.
  defp minutes(planned) do
    for next <- Enum.uniq_by(planned, & &1.item.scheduled_on),
        do: {next.item.scheduled_on, Next.duration_sec(next)}
  end

  @spec state(Facts.t()) :: State.t()
  defdelegate state(facts), to: State, as: :derive

  @doc """
  The planned items dated `from` or later, in Home's order, each with its workout.
  An item whose workout can no longer be started (archived, say) is passed over.
  """
  @spec planned(Scope.t(), Date.t()) :: [Next.t()]
  def planned(%Scope{} = scope, %Date{} = from) do
    for item <- Queue.planned_from(scope, from),
        workout = workout(scope, item.workout),
        do: %Next{item: item, workout: workout}
  end

  defp workout(scope, {:plan, id}) do
    case Workouts.get_library_plan(scope, id) do
      {:ok, plan} -> plan
      {:error, _} -> nil
    end
  end

  defp workout(_scope, {:video, id}) do
    case Repo.get(WorkoutVideo, id) do
      %WorkoutVideo{available: true} = video -> video
      _ -> nil
    end
  end
end
