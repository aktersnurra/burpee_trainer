defmodule BurpeeTrainer.Repo.Migrations.AddShortWeekToUsers do
  use Ecto.Migration

  # The week (its Monday) the owner chose to finish short of its target, so that Home stops
  # asking about it. One is enough: a new week asks anew.
  def change do
    alter table(:users) do
      add :short_week, :date
    end
  end
end
