defmodule BurpeeTrainer.Repo.Migrations.AddReviewToQueueItems do
  use Ecto.Migration

  # The coach's own criticism of the workout it queued. `Queue.Draft.coach/5` requires it;
  # no CHECK, since SQLite takes table constraints only when the table is created.
  def change do
    alter table(:queue_items) do
      add :review, :text
    end
  end
end
