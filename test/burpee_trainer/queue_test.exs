defmodule BurpeeTrainer.QueueTest do
  use BurpeeTrainer.DataCase, async: false
  import BurpeeTrainer.Fixtures
  alias BurpeeTrainer.Queue
  alias BurpeeTrainer.Queue.{Draft, Error, Item}

  @today ~D[2026-12-07]

  setup do
    scope = scope_fixture()
    %{scope: scope, plan: plan_fixture(scope.user)}
  end

  defp coach_draft(plan, date, reason \\ "Your last two sessions held pace to the end.") do
    {:ok, draft} =
      Draft.coach({:plan, plan.id}, date, "Claude", reason, "The rests may be short.")

    draft
  end

  test "a coach's workout is planned with its agent and reason", %{scope: scope, plan: plan} do
    assert {:ok, %Item{} = item} = Queue.schedule(scope, coach_draft(plan, @today))

    assert item.workout == {:plan, plan.id}
    assert item.source == {:coach, "Claude"}
    assert item.reason == "Your last two sessions held pace to the end."
    assert item.status == :planned
    assert Queue.planned_from(scope, @today) == [item]
  end

  test "a coach's workout without a reason or a review cannot be drafted", %{plan: plan} do
    assert {:error, %Error{code: :reason_invalid}} =
             Draft.coach({:plan, plan.id}, @today, "Claude", "  ", "The rests may be short.")

    assert {:error, %Error{code: :reason_invalid}} =
             Draft.coach({:plan, plan.id}, @today, "Claude", nil, "The rests may be short.")

    assert {:error, %Error{code: :review_invalid}} =
             Draft.coach({:plan, plan.id}, @today, "Claude", "A steady day.", " ")
  end

  test "a workout picked by hand has no agent and no reason", %{scope: scope} do
    video = video_fixture()

    assert {:ok, %Item{source: :manual, reason: nil, workout: {:video, id}}} =
             Queue.schedule(scope, Draft.manual({:video, video.id}, @today))

    assert id == video.id
  end

  test "planned items read in date order, from the given day on", %{scope: scope, plan: plan} do
    {:ok, later} = Queue.schedule(scope, coach_draft(plan, ~D[2026-12-09]))
    {:ok, _missed} = Queue.schedule(scope, coach_draft(plan, ~D[2026-12-06]))
    {:ok, today} = Queue.schedule(scope, coach_draft(plan, @today))

    assert Queue.planned_from(scope, @today) == [today, later]
  end

  test "a pick by hand goes ahead of the coach's for the day and replaces an earlier pick",
       %{scope: scope, plan: plan} do
    other = plan_fixture(scope.user)
    {:ok, coach} = Queue.schedule(scope, coach_draft(plan, @today))
    {:ok, first} = Queue.schedule(scope, Draft.manual({:plan, plan.id}, @today))
    {:ok, second} = Queue.schedule(scope, Draft.manual({:plan, other.id}, @today))

    assert Queue.planned_from(scope, @today) == [second, coach]

    assert [%Item{status: :undone, id: undone}] =
             Enum.filter(Queue.items_from(scope, @today), &(&1.status == :undone))

    assert undone == first.id
  end

  test "saving the session an item started makes it done; deleting the session plans it again",
       %{scope: scope, plan: plan} do
    {:ok, item} = Queue.schedule(scope, coach_draft(plan, @today))
    {:ok, session} = Queue.start(scope, item.id, Ecto.UUID.generate())

    assert [%Item{status: :planned}] = Queue.planned_from(scope, @today)

    {:ok, _} =
      BurpeeTrainer.Workouts.complete_session(
        scope,
        session.id,
        %{"burpee_count_actual" => 100, "duration_sec_actual" => 1200},
        :timed
      )

    assert Queue.planned_from(scope, @today) == []
    assert [%Item{status: {:done, done}}] = Queue.items_from(scope, @today)
    assert done == session.id

    {:ok, _} = BurpeeTrainer.Workouts.delete_session(scope, session.id)
    assert [%Item{status: :planned}] = Queue.planned_from(scope, @today)
  end

  # A second screen that has not seen the first start yet, or a link opened twice
  # (formal/queue): a second session would leave the first one stray, and saving the
  # first would leave the item planned.
  test "starting an item again resumes the session it holds", %{scope: scope, plan: plan} do
    {:ok, item} = Queue.schedule(scope, coach_draft(plan, @today))
    {:ok, first} = Queue.start(scope, item.id, Ecto.UUID.generate())

    assert {:ok, again} = Queue.start(scope, item.id, Ecto.UUID.generate())
    assert again.id == first.id

    {:ok, _} =
      BurpeeTrainer.Workouts.complete_session(
        scope,
        first.id,
        %{"burpee_count_actual" => 100, "duration_sec_actual" => 1200},
        :timed
      )

    assert Queue.planned_from(scope, @today) == []
    assert BurpeeTrainer.Workouts.current_started_session(scope) == nil
  end

  test "a skipped item cannot be started, nor another user's", %{scope: scope, plan: plan} do
    {:ok, item} = Queue.schedule(scope, coach_draft(plan, @today))

    assert {:error, %Error{code: :item_not_found}} =
             Queue.start(scope_fixture(), item.id, Ecto.UUID.generate())

    {:ok, _} = Queue.skip(scope, item.id)

    assert {:error, %Error{code: :item_not_planned}} =
             Queue.start(scope, item.id, Ecto.UUID.generate())
  end

  test "the agent skips a planned item; a skipped or done item is not skipped again",
       %{scope: scope, plan: plan} do
    {:ok, item} = Queue.schedule(scope, coach_draft(plan, ~D[2026-12-06]))

    assert {:ok, %Item{status: :skipped}} = Queue.skip(scope, item.id)

    assert {:error, %Error{code: :item_not_planned, context: %{status: :skipped}}} =
             Queue.skip(scope, item.id)

    assert {:error, %Error{code: :item_not_found}} = Queue.skip(scope_fixture(), item.id)
  end

  test "another user can neither see nor skip an item", %{scope: scope, plan: plan} do
    {:ok, item} = Queue.schedule(scope, coach_draft(plan, @today))
    other = scope_fixture()

    assert Queue.planned_from(other, @today) == []
    assert {:error, %Error{code: :item_not_found}} = Queue.skip(other, item.id)
    assert Queue.planned_from(scope, @today) == [item]
  end

  test "a workout the user cannot use is not scheduled", %{scope: scope} do
    foreign = plan_fixture(user_fixture())

    assert {:error, %Error{code: :workout_unavailable}} =
             Queue.schedule(scope, Draft.manual({:plan, foreign.id}, @today))

    assert {:error, %Error{code: :workout_unavailable}} =
             Queue.schedule(scope, Draft.manual({:video, 999_999}, @today))

    assert Queue.planned_from(scope, @today) == []
  end
end
