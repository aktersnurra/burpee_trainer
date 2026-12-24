defmodule BurpeeTrainerWeb.Flows.ArchiveFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.{Accounts, Repo, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Workouts.WorkoutPlan

  setup do
    user = user_fixture()
    {:ok, user} = Accounts.update_timezone(user, "Etc/UTC")
    %{user: user}
  end

  test "archiving a queued workout takes it off Home and the library without losing history", %{
    conn: conn,
    user: user
  } do
    definition = %{
      "version" => 1,
      "name" => "Remove this variation",
      "burpee_type" => "six_count",
      "target_reps" => 140,
      "target_duration_sec" => 1200,
      "pacing_style" => "unbroken",
      "rationale" => "Preserve history.",
      "events" => [
        %{"kind" => "work", "reps" => 70, "sec_per_rep" => 5, "sec_per_burpee" => 5},
        %{"kind" => "rest", "duration_sec" => 500},
        %{"kind" => "work", "reps" => 70, "sec_per_rep" => 5, "sec_per_burpee" => 5}
      ]
    }

    original = plan_fixture(user, %{"definition" => definition, "state" => "published"})
    used_at = DateTime.add(DateTime.utc_now(:second), -86400, :second)

    used =
      Repo.insert!(%BurpeeTrainer.Workouts.WorkoutSession{
        user_id: user.id,
        plan_id: original.id,
        state: :completed,
        source_kind: :plan,
        client_session_id: Ecto.UUID.generate(),
        display_name_snapshot: original.name,
        workout_type_snapshot: original.burpee_type,
        burpee_type: original.burpee_type,
        program_snapshot: original.program_json,
        content_hash: original.content_hash,
        burpee_count_planned: 140,
        duration_sec_planned: 1200,
        burpee_count_actual: 140,
        duration_sec_actual: 1200,
        capture_mode: :timed,
        started_at: DateTime.add(used_at, -1200, :second),
        completed_at: used_at
      })

    queue_fixture(user, original)
    {:ok, view, _} = live(init_test_session(conn, %{user_id: user.id}), ~p"/")
    assert has_element?(view, "#home-workout-name", original.name)
    scope = Scope.for_user(user)
    {:ok, _} = Workouts.archive_plan(scope, original.id)
    archived = Repo.get!(WorkoutPlan, original.id)
    assert archived.state == :archived
    assert archived.definition_json == original.definition_json
    assert archived.program_json == original.program_json
    assert archived.content_hash == original.content_hash
    assert Repo.get!(BurpeeTrainer.Workouts.WorkoutSession, used.id) == used
    BurpeeTrainer.Home.broadcast_changed(scope)
    # The queued item's workout is gone, so Home passes it over: nothing is planned.
    assert has_element?(view, "#home-page[data-home-state=unplanned]")
    refute has_element?(view, "#home-action")
    foreign = plan_fixture(user_fixture(), %{"definition" => definition, "state" => "published"})
    {:error, _} = Workouts.archive_plan(scope, foreign.id)
    assert Repo.get!(WorkoutPlan, foreign.id).state == :published

    {:ok, reloaded, _} = live(init_test_session(conn, %{user_id: user.id}), ~p"/")
    render_click(reloaded, "open_chooser", %{})

    refute has_element?(reloaded, "#home-alternative-plan-#{original.id}")
    assert Repo.get!(BurpeeTrainer.Workouts.WorkoutSession, used.id) == used
    assert Repo.reload!(used) == used
    assert Repo.reload!(foreign).state == :published
  end
end
