defmodule BurpeeTrainer.Repo.Migrations.DropOban do
  use Ecto.Migration

  # Background jobs left with the in-app coach. A database migrated before then has Oban's
  # tables; one created since never did (`AddOban` is empty).
  def up do
    execute("DROP TABLE IF EXISTS oban_jobs")
    execute("DROP TABLE IF EXISTS oban_peers")
  end

  def down, do: :ok
end
