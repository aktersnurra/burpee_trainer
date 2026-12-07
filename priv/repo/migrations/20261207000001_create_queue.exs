defmodule BurpeeTrainer.Repo.Migrations.CreateQueue do
  use Ecto.Migration

  # Raw SQL: SQLite takes CHECK constraints only when the table is created. They keep the
  # rows to what `Queue.Item` can represent.
  def up do
    execute("""
    CREATE TABLE queue_items (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      workout_plan_id INTEGER REFERENCES workout_plans(id),
      workout_video_id INTEGER REFERENCES workout_videos(id),
      scheduled_on TEXT NOT NULL,
      source TEXT NOT NULL CHECK (source IN ('coach', 'manual')),
      agent TEXT,
      reason TEXT,
      status TEXT NOT NULL DEFAULT 'planned'
        CHECK (status IN ('planned', 'done', 'skipped', 'undone')),
      session_id INTEGER REFERENCES workout_sessions(id),
      inserted_at TEXT NOT NULL,
      CONSTRAINT queue_items_one_workout
        CHECK ((workout_plan_id IS NULL) <> (workout_video_id IS NULL)),
      CONSTRAINT queue_items_coach_has_agent_and_reason
        CHECK ((source = 'coach') = (agent IS NOT NULL) AND (source = 'coach') = (reason IS NOT NULL)),
      CONSTRAINT queue_items_done_has_session -- a planned item holds its started session too
        CHECK (status <> 'done' OR session_id IS NOT NULL)
    )
    """)

    create index(:queue_items, [:user_id, :status, :scheduled_on])
  end

  def down do
    drop table(:queue_items)
  end
end
