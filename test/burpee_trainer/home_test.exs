defmodule BurpeeTrainer.HomeTest do
  use BurpeeTrainer.DataCase, async: false

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.{Accounts, Home, Queue, Workouts}
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Queue.Draft

  @now ~U[2025-09-03 12:00:00Z]
  @today ~D[2025-09-03]

  defp queue(scope, plan, date, reason \\ "You held pace to the end last time.") do
    {:ok, draft} =
      Draft.coach({:plan, plan.id}, date, "Claude", reason, "The rests may be short.")

    {:ok, item} = Queue.schedule(scope, draft)
    item
  end

  # Signed up long ago, so that the week's target is the full one.
  defp settled_scope do
    user = user_fixture()

    BurpeeTrainer.Repo.update_all(BurpeeTrainer.Accounts.User,
      set: [inserted_at: ~U[2025-01-01 00:00:00Z]]
    )

    Scope.for_user(BurpeeTrainer.Repo.reload!(user))
  end

  defp trained(scope, at, seconds \\ 1200) do
    free_form_session_fixture(scope.user, %{
      completed_at: at,
      duration_sec_actual: seconds,
      burpee_count_actual: 100
    })
  end

  defp planned_days(scope),
    do: for(item <- Queue.planned_from(scope, ~D[2025-01-01]), do: {item.id, item.scheduled_on})

  test "with minutes left and nothing planned the week is unplanned; with the target met Home is the library" do
    scope = settled_scope()
    # What is planned for the next week does not plan this one.
    next_week = queue(scope, plan_fixture(scope.user), ~D[2025-09-09])

    assert {:ok, facts} = Home.facts(scope, @now)
    assert Home.state(facts) == :unplanned

    trained(scope, ~U[2025-09-02 12:00:00Z], 4800)
    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: ^next_week}} = Home.state(facts)

    {:ok, _} = Queue.skip(scope, next_week.id)
    assert {:ok, facts} = Home.facts(scope, @now)
    assert Home.state(facts) == :library
  end

  test "Home shows the week's first planned item, with its workout" do
    scope = scope_fixture()
    plan = plan_fixture(scope.user)
    _later = queue(scope, plan, ~D[2025-09-05])
    today = queue(scope, plan, @today)

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: ^today, workout: %{id: plan_id}}} = Home.state(facts)
    assert plan_id == plan.id
  end

  test "a workout not done on its day moves to today and pushes the rest of the week" do
    scope = settled_scope()
    plan = plan_fixture(scope.user)
    last_week = queue(scope, plan, ~D[2025-08-31])
    missed = queue(scope, plan, ~D[2025-09-02])
    today = queue(scope, plan, @today)
    friday = queue(scope, plan, ~D[2025-09-05])
    next_week = queue(scope, plan, ~D[2025-09-08])

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: %{scheduled_on: @today} = shown}} = Home.state(facts)
    assert shown.id == missed.id

    # Thursday was free and took up the push, so Friday stays; neither week beside it moves.
    assert planned_days(scope) == [
             {last_week.id, ~D[2025-08-31]},
             {missed.id, @today},
             {today.id, ~D[2025-09-04]},
             {friday.id, ~D[2025-09-05]},
             {next_week.id, ~D[2025-09-08]}
           ]

    assert Enum.map(facts.days, & &1.planned_sec) == [0, 0, 1200, 1200, 1200, 0, 0]
  end

  test "what missed days push past Sunday is skipped, and Home asks about the minutes that no longer fit" do
    scope = settled_scope()
    plan = plan_fixture(scope.user)

    [thu, fri, sat, sun] =
      for day <- 4..7, do: queue(scope, plan, Date.new!(2025, 9, day))

    # Saturday, with Thursday and Friday missed and nothing done: 80 minutes and two days.
    saturday = ~U[2025-09-06 08:00:00Z]
    assert {:ok, facts} = Home.facts(scope, saturday)

    assert planned_days(scope) == [{thu.id, ~D[2025-09-06]}, {fri.id, ~D[2025-09-07]}]
    assert {:ok, %{status: :skipped}} = Queue.fetch(scope, sat.id)
    assert {:ok, %{status: :skipped}} = Queue.fetch(scope, sun.id)
    assert Home.State.shortfall(facts) == %{left_sec: 4800, days: 2, short_sec: 2400}

    # Going on is remembered for this week alone.
    :ok = Accounts.accept_short_week(scope, facts.slot.week_start)
    assert {:ok, facts} = Home.facts(scope, saturday)
    assert Home.State.shortfall(facts) == nil
    assert {:ok, %{short_week_accepted?: false}} = Home.facts(scope, ~U[2025-09-13 08:00:00Z])
  end

  test "a workout picked by hand is Home's next after a missed day too, and the day counts it alone" do
    scope = settled_scope()
    plan = plan_fixture(scope.user)
    picked = plan_fixture(scope.user)
    missed = queue(scope, plan, ~D[2025-09-02])
    assert {:ok, _} = Home.facts(scope, @now)

    {:ok, pick} = Queue.schedule(scope, Draft.manual({:plan, picked.id}, @today))
    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: ^pick}} = Home.state(facts)
    # The coach's waits behind it; Home offers one workout a day, so the day holds one.
    assert Enum.at(facts.days, 2).planned_sec == 1200

    trained(scope, @now)
    {:ok, _} = Queue.skip(scope, pick.id)
    tomorrow = DateTime.add(@now, 1, :day)
    assert {:ok, facts} = Home.facts(scope, tomorrow)
    assert {:planned, %{item: %{id: id, scheduled_on: ~D[2025-09-04]}}} = Home.state(facts)
    assert id == missed.id
  end

  test "with today trained a missed workout waits for tomorrow" do
    scope = settled_scope()
    missed = queue(scope, plan_fixture(scope.user), ~D[2025-09-02])
    trained(scope, DateTime.add(@now, -1, :hour))

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:done_today, _} = Home.state(facts)
    assert planned_days(scope) == [{missed.id, ~D[2025-09-04]}]
  end

  test "a missed day's workout in progress, or finished and not saved, holds the queue where it is" do
    scope = settled_scope()
    plan = plan_fixture(scope.user)
    monday = queue(scope, plan, ~D[2025-09-01])
    today = queue(scope, plan, @today)
    {:ok, session} = Queue.start(scope, monday.id, Ecto.UUID.generate())

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:resume, _} = Home.state(facts)
    assert planned_days(scope) == [{monday.id, ~D[2025-09-01]}, {today.id, @today}]

    # Saved, it was Monday's: today's is still today's.
    {:ok, _} =
      Workouts.complete_session(
        scope,
        session.id,
        %{"burpee_count_actual" => 100, "duration_sec_actual" => 1200},
        :timed
      )

    assert {:ok, _} = Home.facts(scope, @now)
    assert planned_days(scope) == [{today.id, @today}]
  end

  test "a missed workout that was archived takes no day, and another user's week does not move" do
    scope = settled_scope()
    other = scope_fixture()
    archived = plan_fixture(scope.user)
    queue(scope, archived, ~D[2025-09-01])
    missed = queue(scope, plan_fixture(scope.user), ~D[2025-09-02])
    theirs = queue(other, plan_fixture(other.user), ~D[2025-09-02])
    {:ok, _} = Workouts.archive_plan(scope, archived.id)

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: %{scheduled_on: @today, id: id}}} = Home.state(facts)
    assert id == missed.id
    assert planned_days(other) == [{theirs.id, ~D[2025-09-02]}]
  end

  test "another user's queue is never Home's" do
    scope = scope_fixture()
    other = scope_fixture()
    queue(other, plan_fixture(other.user), @today)

    assert {:ok, facts} = Home.facts(scope, @now)
    assert facts.next == nil
  end

  test "an item whose workout was archived is passed over" do
    scope = scope_fixture()
    archived = plan_fixture(scope.user)
    kept = plan_fixture(scope.user)
    queue(scope, archived, @today)
    later = queue(scope, kept, ~D[2025-09-04])
    {:ok, _} = Workouts.archive_plan(scope, archived.id)

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: ^later}} = Home.state(facts)
  end

  test "a day already trained shows its result, whatever is planned" do
    scope = scope_fixture()
    queue(scope, plan_fixture(scope.user), @today)

    free_form_session_fixture(scope.user, %{
      completed_at: DateTime.add(@now, -1, :hour),
      duration_sec_actual: 1200,
      burpee_count_actual: 100
    })

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:done_today, %{today: [_session]}} = Home.state(facts)
  end

  test "an invalid timezone is returned as a Home error" do
    user = %{user_fixture() | timezone: "Invalid/Zone"}

    assert {:error, :invalid_timezone} =
             Home.facts(Scope.for_user(user), DateTime.utc_now(:second))
  end
end
