defmodule BurpeeTrainer.Repo.Migrations.AddStartChoicesToUsers do
  use Ecto.Migration

  # How the account last started a workout (camera, warm-up). A device keeps its own in
  # cookies; this is what the workout card in Claude starts from, since it cannot read them.
  def change do
    alter table(:users) do
      add :start_camera, :boolean, null: false, default: false
      add :start_warmup, :boolean, null: false, default: true
    end
  end
end
