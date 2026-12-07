defmodule BurpeeTrainerWeb.Flows.ArchiveFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.{Accounts, Repo}
  alias BurpeeTrainer.Workouts.WorkoutPlan

  setup do
    user = user_fixture()
    {:ok, user} = Accounts.update_timezone(user, "Etc/UTC")
    %{user: user}
  end

  test "chooser soft deletes an owned selected workout without losing history", %{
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
    view |> element("#home-summary") |> render_click()
    render_click(view, "open_chooser", %{})

    # The first tap arms the trash; only the second deletes.
    view |> element("#home-delete-workout-#{original.id}") |> render_click()
    assert Repo.get!(WorkoutPlan, original.id).state == :published
    view |> element("#home-delete-workout-#{original.id}") |> render_click()
    archived = Repo.get!(WorkoutPlan, original.id)
    assert archived.state == :archived
    assert archived.definition_json == original.definition_json
    assert archived.program_json == original.program_json
    assert archived.content_hash == original.content_hash
    assert Repo.get!(BurpeeTrainer.Workouts.WorkoutSession, used.id) == used
    refute has_element?(view, "#home-alternative-plan-#{original.id}")
    # The queued item's workout is gone, so Home passes it over: nothing is planned.
    assert has_element?(view, "#home-page[data-home-state=library]")
    refute has_element?(view, "#home-action")
    foreign = plan_fixture(user_fixture(), %{"definition" => definition, "state" => "published"})
    for _ <- 1..2, do: render_click(view, "delete_workout", %{"id" => to_string(foreign.id)})
    assert Repo.get!(WorkoutPlan, foreign.id).state == :published

    {:ok, reloaded, _} = live(init_test_session(conn, %{user_id: user.id}), ~p"/")
    render_click(reloaded, "open_chooser", %{})

    refute has_element?(reloaded, "#home-alternative-plan-#{original.id}")
    assert Repo.get!(BurpeeTrainer.Workouts.WorkoutSession, used.id) == used
    assert Repo.reload!(used) == used
    assert Repo.reload!(foreign).state == :published
  end
end
