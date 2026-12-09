defmodule BurpeeTrainer.HomeTest do
  use BurpeeTrainer.DataCase, async: false

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.{Home, Queue, Workouts}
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

  test "with nothing planned Home is the library" do
    scope = scope_fixture()
    plan_fixture(scope.user)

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

  test "a workout not done on its day stays next for the rest of its week" do
    scope = scope_fixture()
    plan = plan_fixture(scope.user)
    _last_week = queue(scope, plan, ~D[2025-08-31])
    missed = queue(scope, plan, ~D[2025-09-02])
    _today = queue(scope, plan, @today)

    assert {:ok, facts} = Home.facts(scope, @now)
    assert {:planned, %{item: ^missed}} = Home.state(facts)
    assert facts.week_left == 2
  end

  test "another user's queue is never Home's" do
    scope = scope_fixture()
    other = scope_fixture()
    queue(other, plan_fixture(other.user), @today)

    assert {:ok, facts} = Home.facts(scope, @now)
    assert Home.state(facts) == :library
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
