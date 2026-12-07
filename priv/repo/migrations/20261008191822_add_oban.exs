defmodule BurpeeTrainer.Repo.Migrations.AddOban do
  use Ecto.Migration

  # The app ran background jobs on Oban until the coach moved out of it. The dependency is
  # gone, so this no longer creates Oban's tables; `DropOban` removes them where it once did.
  def up, do: :ok
  def down, do: :ok
end
