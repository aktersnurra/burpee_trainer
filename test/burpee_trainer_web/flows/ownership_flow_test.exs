defmodule BurpeeTrainerWeb.Flows.OwnershipFlowTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.{Repo, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Memory
  alias BurpeeTrainer.Workouts.{WorkoutPlan, WorkoutSession}

  test "foreign selection, archive, memory, and session mount leave rows unchanged",
       %{conn: conn} do
    owner = user_fixture()
    attacker = user_fixture()

    own = plan_fixture(attacker)
    foreign = plan_fixture(owner)

    {:ok, slot} =
      BurpeeTrainer.Coach.Policy.required_slot(
        Scope.for_user(attacker),
        DateTime.utc_now(:second)
      )

    {:ok, selected} = Workouts.ensure_home_selection(Scope.for_user(attacker), slot)
    {:ok, _selected} = Workouts.select_home_workout(Scope.for_user(attacker), selected, own.id)
    selected_before = Workouts.ensure_home_selection(Scope.for_user(attacker), slot)
    {:ok, view, _} = live(init_test_session(conn, %{user_id: attacker.id}), ~p"/")
    render_click(view, "select_alternative", %{"id" => "#{foreign.id}", "kind" => "plan"})
    assert Workouts.ensure_home_selection(Scope.for_user(attacker), slot) == selected_before
    for _ <- 1..2, do: render_click(view, "delete_workout", %{"id" => "#{foreign.id}"})
    assert Repo.get!(WorkoutPlan, foreign.id).state == :published

    owner_scope = Scope.for_user(owner)

    {:ok, _} =
      Memory.write(owner_scope, "user", [%{"action" => "add", "content" => "Trains mornings"}])

    [owner_note] = Memory.list(owner_scope)
    assert Memory.list(owner_scope) == [owner_note]
    assert Memory.list(Scope.for_user(attacker)) == []

    {:ok, foreign_session} =
      Workouts.start_plan(Scope.for_user(owner), foreign.id, Ecto.UUID.generate())

    assert {:error, {:live_redirect, %{to: "/"}}} =
             live(
               init_test_session(conn, %{user_id: attacker.id}),
               ~p"/session/#{foreign_session.id}"
             )

    assert Repo.get!(WorkoutSession, foreign_session.id).state == :started
  end

  test "stale selection is rejected without changing the current selected tuple", _context do
    user = user_fixture()
    first = plan_fixture(user)
    second = plan_fixture(user)
    third = plan_fixture(user)

    {:ok, slot} =
      BurpeeTrainer.Coach.Policy.required_slot(Scope.for_user(user), DateTime.utc_now(:second))

    {:ok, stale} = Workouts.ensure_home_selection(Scope.for_user(user), slot)
    {:ok, current} = Workouts.select_home_workout(Scope.for_user(user), stale, first.id)
    assert {:ok, _} = Workouts.select_home_workout(Scope.for_user(user), current, second.id)
    before = Workouts.ensure_home_selection(Scope.for_user(user), slot)
    assert {:error, _} = Workouts.select_home_workout(Scope.for_user(user), stale, third.id)
    assert Workouts.ensure_home_selection(Scope.for_user(user), slot) == before
  end

  test "an archived replay leaves persisted rows unchanged", _context do
    user = user_fixture()
    plan = plan_fixture(user)
    assert {:ok, archived} = Workouts.archive_plan(Scope.for_user(user), plan.id)
    archived_before = Repo.get!(WorkoutPlan, archived.id)
    assert {:error, _} = Workouts.archive_plan(Scope.for_user(user), archived.id)
    assert Repo.get!(WorkoutPlan, archived.id) == archived_before
  end

  test "foreign and completed-session completion attempts leave sealed rows unchanged",
       _context do
    owner = user_fixture()
    intruder = user_fixture()
    plan = plan_fixture(owner)

    assert {:ok, started} =
             Workouts.start_plan(Scope.for_user(owner), plan.id, Ecto.UUID.generate())

    attrs = %{"burpee_count_actual" => 1, "duration_sec_actual" => 1}
    started_before = Repo.get!(WorkoutSession, started.id)

    assert {:error, _} =
             Workouts.complete_session(Scope.for_user(intruder), started.id, attrs, :timed)

    assert Repo.get!(WorkoutSession, started.id) == started_before

    assert {:ok, completed} =
             Workouts.complete_session(Scope.for_user(owner), started.id, attrs, :timed)

    completed_before = Repo.get!(WorkoutSession, completed.id)

    assert {:error, _} =
             Workouts.complete_session(Scope.for_user(owner), completed.id, attrs, :timed)

    assert Repo.get!(WorkoutSession, completed.id) == completed_before
  end
end
