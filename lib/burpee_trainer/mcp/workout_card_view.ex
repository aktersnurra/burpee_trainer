defmodule BurpeeTrainer.Mcp.WorkoutCardView do
  @moduledoc """
  The workout card as an MCP Apps resource: one self-contained HTML page the host draws in
  the chat. It loads nothing from the network, so the host's default content policy holds.
  """

  @path Application.app_dir(:burpee_trainer, "priv/mcp/workout_card.html")
  @external_resource @path
  @html File.read!(@path)

  def uri, do: "ui://burpee/workout-card"
  def mime_type, do: "text/html;profile=mcp-app"
  def html, do: @html

  @doc """
  The origin Claude serves the card from: the first 32 hex digits of the SHA-256 of the
  server's URL, under claudemcpcontent.com.
  """
  @spec domain(String.t()) :: String.t()
  def domain(server_url) do
    hash = :crypto.hash(:sha256, server_url) |> Base.encode16(case: :lower)
    binary_part(hash, 0, 32) <> ".claudemcpcontent.com"
  end
end
