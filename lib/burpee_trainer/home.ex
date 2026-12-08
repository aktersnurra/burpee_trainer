defmodule BurpeeTrainer.Home do
  @moduledoc "What Home shows: load facts once, derive one state purely."

  alias BurpeeTrainer.{History, Queue, Repo, Workouts}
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
      {:ok,
       %Facts{
         slot: slot,
         started_session: Workouts.current_started_session(scope),
         next: scope |> planned(slot.slot_date) |> List.first(),
         results: results
       }}
    else
      {:error, _reason} -> {:error, :invalid_timezone}
    end
  end

  @spec state(Facts.t()) :: State.t()
  defdelegate state(facts), to: State, as: :derive

  @doc """
  The planned items dated `today` or later, in Home's order, each with its workout. An item
  whose workout can no longer be started (archived, say) is passed over.
  """
  @spec planned(Scope.t(), Date.t()) :: [Next.t()]
  def planned(%Scope{} = scope, %Date{} = today) do
    for item <- Queue.planned_from(scope, today),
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
