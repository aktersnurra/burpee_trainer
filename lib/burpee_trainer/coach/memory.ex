defmodule BurpeeTrainer.Coach.Memory do
  @moduledoc """
  What the coach remembers about the owner, kept the way the Hermes agent keeps its memory:
  two bounded stores of short entries, `user` (who the athlete is: their schedule, body,
  likes and what they train for; #{1_375} chars) and `memory` (the coach's notes on coaching
  them: what worked, agreements made; #{2_200} chars).

  Claude writes them with the memory tool (`Tools.Memory`): add, patch and remove, matched
  by text, checked as one batch by `Memory.Ops`, and reads them as a snapshot
  (`snapshot/1`) in its coach context. Forgotten entries keep their date.
  """
  use Ecto.Schema
  import Ecto.Query
  alias BurpeeTrainer.{Repo, Accounts.Scope}
  alias BurpeeTrainer.Coach.Memory.Ops

  @type t :: %__MODULE__{}
  schema "coach_notes" do
    field :user_id, :integer
    field :store, :string, default: "user"
    field :text, :string
    field :supersedes_id, :integer
    field :forgotten_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end

  @labels %{
    "user" => "USER PROFILE (who the athlete is)",
    "memory" => "MEMORY (your notes on coaching them)"
  }

  @doc "The owner's entries in both stores, or one store, oldest first."
  @spec list(Scope.t()) :: [t()]
  @spec list(Scope.t(), String.t()) :: [t()]
  def list(%Scope{user: %{id: id}}),
    do:
      Repo.all(
        from n in __MODULE__,
          where: n.user_id == ^id and is_nil(n.forgotten_at),
          order_by: [asc: n.inserted_at, asc: n.id]
      )

  def list(%Scope{} = scope, store), do: scope |> list() |> Enum.filter(&(&1.store == store))

  @doc "Each store's entries and usage, as the owner and Claude read them."
  @spec stores(Scope.t()) :: [
          %{store: String.t(), entries: [t()], usage: String.t(), percent: non_neg_integer()}
        ]
  def stores(%Scope{} = scope) do
    entries = list(scope)

    for store <- Ops.stores() do
      kept = Enum.filter(entries, &(&1.store == store))
      texts = Enum.map(kept, & &1.text)

      %{
        store: store,
        entries: kept,
        usage: Ops.usage(store, texts),
        percent: Ops.percent(store, texts)
      }
    end
  end

  @doc """
  Both stores as the prompt reads them, the way Hermes injects its memory: a header with the
  usage, and the entries separated by `§`. Taken once when a turn starts.
  """
  @spec snapshot(Scope.t()) :: String.t()
  def snapshot(%Scope{} = scope) do
    rule = String.duplicate("═", 46)

    scope
    |> stores()
    |> Enum.map_join("\n\n", fn %{store: store, entries: entries, usage: usage, percent: percent} ->
      body =
        case entries do
          [] -> "(empty)"
          entries -> Enum.map_join(entries, Ops.separator(), & &1.text)
        end

      "#{rule}\n#{@labels[store]} [#{percent}% — #{usage} chars]\n#{rule}\n#{body}"
    end)
  end

  @doc """
  Applies a batch of operations to one store (see `Ops.plan/3`) in one transaction and tells
  the owner's screens. Returns the store's live state, or why nothing changed; either is
  what the coach reads back.
  """
  @spec write(Scope.t(), String.t(), term()) :: {:ok, map()} | {:error, map()}
  def write(%Scope{user: %{id: id}} = scope, store, operations) do
    result =
      Repo.immediate_transaction(fn ->
        entries = list(scope, store)

        case Ops.plan(store, Enum.map(entries, &Map.take(&1, [:id, :text])), operations) do
          {:ok, plan} -> apply_plan(id, store, entries, plan)
          {:error, rejection} -> Repo.rollback(rejection)
        end
      end)

    case result do
      {:ok, {changed?, notes}} ->
        if changed?, do: broadcast(scope)
        texts = scope |> list(store) |> Enum.map(& &1.text)

        {:ok,
         %{
           "success" => true,
           "target" => store,
           "changed" => changed?,
           "entries" => texts,
           "usage" => Ops.usage(store, texts)
         }
         |> then(&if(notes == [], do: &1, else: Map.put(&1, "notes", notes)))}

      {:error, %{} = rejection} ->
        {:error, rejection}
    end
  end

  # Inside write/3's transaction: forget and add what the plan says, and report whether
  # anything changed.
  defp apply_plan(user_id, store, entries, plan) do
    now = DateTime.utc_now()

    for note <- entries, note.id in plan.forget do
      note |> Ecto.Changeset.change(forgotten_at: now) |> Repo.update!()
    end

    for %{text: text, supersedes: supersedes} <- plan.add do
      Repo.insert!(%__MODULE__{
        user_id: user_id,
        store: store,
        text: text,
        supersedes_id: supersedes
      })
    end

    {plan.add != [] or plan.forget != [], plan.notes}
  end

  @spec topic(Scope.t()) :: String.t()
  def topic(%Scope{user: %{id: id}}), do: "coach_memory:#{id}"

  @spec subscribe(Scope.t()) :: :ok | {:error, term()}
  def subscribe(%Scope{} = scope),
    do: Phoenix.PubSub.subscribe(BurpeeTrainer.PubSub, topic(scope))

  defp broadcast(scope),
    do: Phoenix.PubSub.broadcast(BurpeeTrainer.PubSub, topic(scope), :coach_memory)
end
