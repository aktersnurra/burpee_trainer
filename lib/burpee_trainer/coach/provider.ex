defmodule BurpeeTrainer.Coach.Provider do
  @moduledoc """
  The assistants that can coach through the MCP server, and how Home opens each: its name
  and the link that starts a new chat with a prompt typed. Pure.
  """

  @type t :: :claude | :chatgpt

  @providers [:claude, :chatgpt]

  @spec all() :: [t()]
  def all, do: @providers

  @spec name(t()) :: String.t()
  def name(:claude), do: "Claude"
  def name(:chatgpt), do: "ChatGPT"

  @doc "The provider's site, whose page links to its icon."
  @spec site(t()) :: String.t()
  def site(:claude), do: "https://claude.ai/"
  def site(:chatgpt), do: "https://chatgpt.com/"

  @doc "A stored or submitted provider, checked against the known ones."
  @spec parse(term()) :: {:ok, t()} | :error
  def parse(raw) when is_binary(raw) do
    case Enum.find(@providers, &(Atom.to_string(&1) == raw)) do
      nil -> :error
      provider -> {:ok, provider}
    end
  end

  def parse(_raw), do: :error

  @doc "The provider behind an MCP client, from the name it gives in `initialize`."
  @spec from_client_name(term()) :: {:ok, t()} | :error
  def from_client_name(name) when is_binary(name) do
    name = String.downcase(name)

    cond do
      String.contains?(name, ["claude", "anthropic"]) -> {:ok, :claude}
      String.contains?(name, ["chatgpt", "openai"]) -> {:ok, :chatgpt}
      true -> :error
    end
  end

  def from_client_name(_name), do: :error

  @doc "The provider's app on a new chat with `prompt` typed; the owner sends it."
  @spec chat_url(t(), String.t()) :: String.t()
  def chat_url(:claude, prompt),
    do: "https://claude.ai/new?" <> URI.encode_query(%{"q" => prompt})

  def chat_url(:chatgpt, prompt),
    do: "https://chatgpt.com/?" <> URI.encode_query(%{"q" => prompt})
end
