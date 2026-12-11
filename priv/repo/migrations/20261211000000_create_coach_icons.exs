defmodule BurpeeTrainer.Repo.Migrations.CreateCoachIcons do
  use Ecto.Migration

  # The icon of a coach whose mark does not ship with the app, fetched once when it first
  # connects: the image itself and its type.
  def change do
    create table(:coach_icons, primary_key: false) do
      add :provider, :string, primary_key: true
      add :mime, :string, null: false
      add :data, :binary, null: false
      timestamps(type: :utc_datetime)
    end
  end
end
