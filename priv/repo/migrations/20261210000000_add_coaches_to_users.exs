defmodule BurpeeTrainer.Repo.Migrations.AddCoachesToUsers do
  use Ecto.Migration

  # The assistants that have connected to the account through MCP, the default first, as a
  # JSON list (SQLite has no array column). Empty until one connects: the coach is Claude.
  def change do
    alter table(:users) do
      add :coaches, :text, null: false, default: "[]"
    end
  end
end
