defmodule BurpeeTrainer.Mcp.WeekCardView do
  @moduledoc """
  The week card as an MCP Apps resource: one self-contained HTML page the host draws in the
  chat, like `BurpeeTrainer.Mcp.WorkoutCardView`.
  """

  @path Application.app_dir(:burpee_trainer, "priv/mcp/week_card.html")
  @external_resource @path
  @html File.read!(@path)

  def uri, do: "ui://burpee/week-card"
  def html, do: @html
end
