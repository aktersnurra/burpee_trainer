defmodule BurpeeTrainer.Coach.Icons do
  @moduledoc """
  The stored icon of each coach that has none shipped with the app. When an assistant
  connects and its icon is not stored yet, `ensure/2` takes the one it sent in `initialize`,
  or failing that the one its site links to, and keeps it. Claude's mark ships with the app.
  """

  use Ecto.Schema

  alias BurpeeTrainer.Coach.{Icon, Provider}
  alias BurpeeTrainer.Repo

  @primary_key {:provider, :string, autogenerate: false}
  schema "coach_icons" do
    field(:mime, :string)
    field(:data, :binary)
    timestamps(type: :utc_datetime)
  end

  @spec get(Provider.t()) :: {:ok, Icon.image()} | :error
  def get(provider) do
    case Repo.get(__MODULE__, Atom.to_string(provider)) do
      nil -> :error
      %__MODULE__{mime: mime, data: data} -> {:ok, %{mime: mime, data: data}}
    end
  end

  @spec put(Provider.t(), Icon.image()) :: :ok
  def put(provider, %{mime: mime, data: data}) do
    Repo.insert!(%__MODULE__{provider: Atom.to_string(provider), mime: mime, data: data},
      on_conflict: {:replace, [:mime, :data, :updated_at]},
      conflict_target: :provider
    )

    :ok
  end

  @doc "Stores the provider's icon unless it has one: from `client_icons` (`clientInfo.icons`), else from its site."
  @spec ensure(Provider.t(), term()) :: :ok | {:error, :no_icon}
  def ensure(:claude, _client_icons), do: :ok

  def ensure(provider, client_icons) do
    with :error <- get(provider),
         {:ok, image} <- find(Icon.from_client(client_icons), provider) do
      put(provider, image)
    else
      {:ok, %{mime: _}} -> :ok
      :error -> {:error, :no_icon}
    end
  end

  @doc "`ensure/2` off the request: connecting does not wait for a fetch."
  @spec ensure_later(Provider.t(), term()) :: :ok
  def ensure_later(provider, client_icons) do
    case Application.get_env(:burpee_trainer, :coach_icon_fetch, :async) do
      :sync ->
        _ = ensure(provider, client_icons)

      :async ->
        {:ok, _pid} =
          Task.Supervisor.start_child(BurpeeTrainer.TaskSupervisor, fn ->
            ensure(provider, client_icons)
          end)
    end

    :ok
  end

  defp find(sources, provider) do
    Enum.find_value(sources, &image/1) || from_site(Provider.site(provider)) || :error
  end

  defp image({:image, image}), do: {:ok, image}

  defp image({:url, url}) do
    with {:ok, content_type, body} <- http().get(url),
         {:ok, image} <- Icon.accept(content_type, body) do
      {:ok, image}
    else
      _ -> nil
    end
  end

  defp from_site(site) do
    case http().get(site) do
      {:ok, _content_type, html} ->
        html |> Icon.links(site) |> Enum.find_value(&image({:url, &1}))

      _ ->
        nil
    end
  end

  defp http, do: Application.get_env(:burpee_trainer, :coach_icon_http, __MODULE__.Http)

  defmodule Http do
    @moduledoc "A GET over https with OTP's own client: the content type and the body, or why not."

    @spec get(String.t()) :: {:ok, String.t(), binary()} | {:error, term()}
    def get("https://" <> _ = url) do
      http = [
        timeout: 10_000,
        connect_timeout: 5_000,
        ssl: [
          verify: :verify_peer,
          cacerts: :public_key.cacerts_get(),
          depth: 4,
          customize_hostname_check: [
            match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
          ]
        ]
      ]

      request = {String.to_charlist(url), [{~c"user-agent", ~c"icon-fetch"}]}

      case :httpc.request(:get, request, http, body_format: :binary) do
        {:ok, {{_version, 200, _reason}, headers, body}} ->
          {:ok, content_type(headers), body}

        {:ok, {{_version, status, _reason}, _headers, _body}} ->
          {:error, {:status, status}}

        {:error, reason} ->
          {:error, reason}
      end
    end

    def get(_url), do: {:error, :not_https}

    defp content_type(headers) do
      case List.keyfind(headers, ~c"content-type", 0) do
        {_, value} -> List.to_string(value)
        nil -> ""
      end
    end
  end
end
