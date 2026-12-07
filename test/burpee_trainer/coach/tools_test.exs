defmodule BurpeeTrainer.Coach.ToolsTest do
  use BurpeeTrainer.DataCase, async: false
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Coach.Tools.{Goals, ProposeGoal}

  test "goal proposal and confirmation are scoped" do
    scope = scope_fixture()

    args = %{
      "burpee_type" => "six_count",
      "burpee_count_target" => 150,
      "date_target" => Date.to_iso8601(Date.add(Date.utc_today(), 42))
    }

    assert {:ok, %{"goal_id" => id, "status" => "proposed"}} = ProposeGoal.call(scope, args, %{})
    assert {:error, :not_found} = BurpeeTrainer.Goals.confirm(scope_fixture(), id)
    assert {:ok, %{status: :active}} = BurpeeTrainer.Goals.confirm(scope, id)
    assert {:ok, %{"goal_id" => proposed_id}} = ProposeGoal.call(scope, args, %{})
    assert {:error, :not_found} = BurpeeTrainer.Goals.dismiss(scope_fixture(), proposed_id)
    assert {:ok, %{status: :abandoned}} = BurpeeTrainer.Goals.dismiss(scope, proposed_id)
    assert BurpeeTrainer.Goals.get_active_goal(scope, :six_count).id == id
  end

  test "goal baseline covers all six weeks, and progress excludes foreign sessions" do
    scope = scope_fixture()
    other = scope_fixture()

    logged(scope, 75, 1200, DateTime.add(DateTime.utc_now(:second), -30, :day))
    logged(other, 300, 1200, DateTime.utc_now(:second))
    for _ <- 1..17, do: logged(scope, 10, 1200, DateTime.utc_now(:second))

    args = %{
      "burpee_type" => "six_count",
      "burpee_count_target" => 150,
      "date_target" => Date.to_iso8601(Date.add(Date.utc_today(), 42))
    }

    assert {:ok, %{"goal_id" => id}} = ProposeGoal.call(scope, args, %{})
    assert Repo.get!(BurpeeTrainer.Goals.Goal, id).burpee_count_baseline == 75
    logged(scope, 100, 1200, DateTime.utc_now(:second))

    assert {:ok,
            %{"goals" => [%{"progress" => %{"current_reps" => 100, "fraction" => fraction}}]}} =
             Goals.call(scope, %{}, %{})

    assert_in_delta fraction, 1 / 3, 0.0001
  end

  test "a goal counts only 20-minute sessions, for its starting point and its progress" do
    scope = scope_fixture()
    now = DateTime.utc_now(:second)
    logged(scope, 180, 1800, DateTime.add(now, -2, :day))
    logged(scope, 140, 1200, DateTime.add(now, -1, :day))

    args = %{
      "burpee_type" => "six_count",
      "burpee_count_target" => 200,
      "date_target" => Date.to_iso8601(Date.add(Date.utc_today(), 42))
    }

    assert {:ok, %{"goal_id" => id}} = ProposeGoal.call(scope, args, %{})
    assert {:ok, _} = BurpeeTrainer.Goals.confirm(scope, id)
    assert Repo.get!(BurpeeTrainer.Goals.Goal, id).burpee_count_baseline == 140
    logged(scope, 205, 900, now)

    assert {:ok, %{"goals" => [%{"progress" => %{"current_reps" => 140}}]}} =
             Goals.call(scope, %{}, %{})
  end

  test "invalid goal targets return actionable validation fields without creating goals" do
    scope = scope_fixture()

    args = %{
      "burpee_type" => "six_count",
      "burpee_count_target" => 400,
      "date_target" => Date.to_iso8601(Date.add(Date.utc_today(), 42))
    }

    assert {:error, detail} = ProposeGoal.call(scope, args, %{})
    assert detail =~ "burpee_count_target"
    assert detail =~ "cannot exceed 325"
    assert BurpeeTrainer.Goals.list(scope) == []
  end

  defp logged(scope, reps, duration, completed_at) do
    Repo.insert!(%BurpeeTrainer.Workouts.WorkoutSession{
      user_id: scope.user.id,
      state: :completed,
      source_kind: :manual,
      display_name_snapshot: "Logged",
      workout_type_snapshot: :six_count,
      burpee_type: :six_count,
      burpee_count_actual: reps,
      duration_sec_actual: duration,
      completed_at: completed_at,
      capture_mode: :logged
    })
  end
end
