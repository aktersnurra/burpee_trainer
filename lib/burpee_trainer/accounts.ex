defmodule BurpeeTrainer.Accounts do
  @moduledoc """
  OIDC-backed authentication context. All data elsewhere is scoped by
  `user_id`; the app is multi-user-capable even though only one user
  actually exists.
  """

  import Ecto.Query

  alias BurpeeTrainer.Accounts.{Scope, User}
  alias BurpeeTrainer.Coach.Provider
  alias BurpeeTrainer.Repo

  @doc """
  Fetch a user by id, returning nil if not found.
  """
  @spec get_user(integer) :: User.t() | nil
  def get_user(id), do: Repo.get(User, id)

  @doc "Every user, for work the server does on its own schedule."
  @spec list_users() :: [User.t()]
  def list_users, do: Repo.all(User)

  @doc """
  Fetch a user by username, returning nil if not found.
  """
  @spec get_user_by_username(String.t()) :: User.t() | nil
  def get_user_by_username(username) when is_binary(username) do
    Repo.one(from(u in User, where: u.username == ^username))
  end

  @doc """
  Fetch the user linked to an OIDC subject identifier. Returns nil when
  the sub is blank or unknown. Never creates a user.
  """
  @spec get_user_by_oidc_sub(String.t() | nil) :: User.t() | nil
  def get_user_by_oidc_sub(sub) when is_binary(sub) and sub != "" do
    Repo.one(from u in User, where: u.oidc_sub == ^sub)
  end

  def get_user_by_oidc_sub(_sub), do: nil

  @doc """
  Link an OIDC subject identifier to an existing user. Used by the
  `mix burpee_trainer.link_oidc` task, never during a login request.
  """
  @spec link_oidc_sub(User.t(), String.t()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def link_oidc_sub(%User{} = user, sub) when is_binary(sub) do
    user
    |> User.oidc_link_changeset(sub)
    |> Repo.update()
  end

  @doc """
  Resolve an OIDC identity to a local user, linking or creating as needed.

  Order matters:

    1. A user already linked to this `sub` — the steady state after first login.
    2. A user with this username and no `sub` yet — adopted, so an existing
       account keeps its history instead of being shadowed by a new one.
    3. A user with this username already linked to a *different* `sub` —
       refused. Two identities claiming one account is a conflict to surface,
       never to resolve by guessing.
    4. Nobody with this username — created and linked.

  Runs in a transaction so a concurrent callback cannot create the same
  username twice; the unique indexes on `username` and `oidc_sub` are the
  backstop.
  """
  @spec resolve_oidc_identity(String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :username_missing | :sub_conflict | Ecto.Changeset.t()}
  def resolve_oidc_identity(sub, username)

  def resolve_oidc_identity(sub, username)
      when is_binary(sub) and sub != "" and is_binary(username) and username != "" do
    Repo.transaction(fn ->
      case get_user_by_oidc_sub(sub) do
        %User{} = user ->
          user

        nil ->
          case get_user_by_username(username) do
            nil ->
              case create_user(%{"username" => username, "oidc_sub" => sub}) do
                {:ok, user} -> user
                {:error, changeset} -> Repo.rollback(changeset)
              end

            %User{oidc_sub: nil} = user ->
              case link_oidc_sub(user, sub) do
                {:ok, linked} -> linked
                {:error, changeset} -> Repo.rollback(changeset)
              end

            %User{} ->
              Repo.rollback(:sub_conflict)
          end
      end
    end)
  end

  def resolve_oidc_identity(_sub, _username), do: {:error, :username_missing}

  @doc """
  Create a user. Users are normally provisioned in Pocket ID; this is for
  seeding and tests.
  """
  @spec create_user(map) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def create_user(attrs) do
    %User{}
    |> User.registration_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  How the account last started a workout: with the camera, with the warm-up. A device keeps
  its own (`BurpeeTrainerWeb.StartChoices`); the workout card in Claude starts from this.
  """
  @spec start_choices(Scope.t()) :: %{String.t() => boolean()}
  def start_choices(%Scope{user: %User{id: id}}) do
    {camera, warmup} =
      Repo.one!(from u in User, where: u.id == ^id, select: {u.start_camera, u.start_warmup})

    %{"camera" => camera, "warmup" => warmup}
  end

  @doc "Remembers how the account last started a workout."
  @spec remember_start_choices(Scope.t(), %{String.t() => boolean()}) :: :ok
  def remember_start_choices(%Scope{user: %User{id: id}}, %{
        "camera" => camera,
        "warmup" => warmup
      })
      when is_boolean(camera) and is_boolean(warmup) do
    Repo.update_all(from(u in User, where: u.id == ^id),
      set: [start_camera: camera, start_warmup: warmup]
    )

    :ok
  end

  @doc "Whether the owner chose to finish the week starting on `week_start` short of its target."
  @spec short_week_accepted?(Scope.t(), Date.t()) :: boolean()
  def short_week_accepted?(%Scope{user: %User{id: id}}, %Date{} = week_start),
    do: Repo.exists?(from u in User, where: u.id == ^id and u.short_week == ^week_start)

  @doc "Remembers that the owner finishes this week short of its target; the next week asks anew."
  @spec accept_short_week(Scope.t(), Date.t()) :: :ok
  def accept_short_week(%Scope{user: %User{id: id}}, %Date{} = week_start) do
    Repo.update_all(from(u in User, where: u.id == ^id), set: [short_week: week_start])
    :ok
  end

  @doc """
  The assistants that coach this account, the default first. Claude is always one of them:
  it is the coach until the owner picks another that has connected.
  """
  @spec coaches(Scope.t()) :: [Provider.t(), ...]
  def coaches(%Scope{user: %User{id: id}}) do
    stored =
      Repo.one!(from u in User, where: u.id == ^id, select: u.coaches)
      |> Jason.decode!()
      |> Enum.flat_map(fn raw ->
        case Provider.parse(raw) do
          {:ok, provider} -> [provider]
          :error -> []
        end
      end)

    if :claude in stored, do: stored, else: [:claude | stored]
  end

  @doc "Notes that an assistant connected through MCP; it does not become the default."
  @spec note_coach(Scope.t(), Provider.t()) :: :ok
  def note_coach(%Scope{} = scope, provider) when is_atom(provider) do
    coaches = coaches(scope)
    if provider in coaches, do: :ok, else: put_coaches(scope, coaches ++ [provider])
  end

  @doc "Makes a connected assistant the one Home's links open."
  @spec set_default_coach(Scope.t(), Provider.t()) :: :ok | {:error, :not_connected}
  def set_default_coach(%Scope{} = scope, provider) when is_atom(provider) do
    coaches = coaches(scope)

    if provider in coaches,
      do: put_coaches(scope, [provider | List.delete(coaches, provider)]),
      else: {:error, :not_connected}
  end

  defp put_coaches(%Scope{user: %User{id: id}}, coaches) do
    Repo.update_all(from(u in User, where: u.id == ^id),
      set: [coaches: Jason.encode!(Enum.map(coaches, &Atom.to_string/1))]
    )

    :ok
  end

  @doc """
  Persist a valid IANA timezone, avoiding a database write when an already-provisioned timezone is unchanged.
  """
  @spec update_timezone(User.t(), String.t()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def update_timezone(%User{} = user, timezone) do
    update_timezone_at(user, timezone, DateTime.utc_now(:second))
  end

  @doc false
  @spec update_timezone_at(User.t(), String.t(), DateTime.t()) ::
          {:ok, User.t()} | {:error, Ecto.Changeset.t() | term()}
  def update_timezone_at(%User{} = user, timezone, %DateTime{} = _now) do
    changeset = User.timezone_changeset(user, %{timezone: timezone})

    if changeset.valid? and user.timezone == timezone and user.timezone_provisioned do
      {:ok, user}
    else
      Repo.transaction(fn ->
        case Repo.update(changeset) do
          {:ok, updated_user} -> updated_user
          {:error, changeset} -> Repo.rollback(changeset)
        end
      end)
    end
  end
end
