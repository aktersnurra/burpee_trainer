defmodule BurpeeTrainer.Home.StateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BurpeeTrainer.Home.{Facts, Next, State}

  defp facts_gen do
    gen all(
          home_state <- member_of([:workout_needed, :done_today, :week_complete]),
          started_id <- one_of([constant(nil), positive_integer()]),
          next_id <- one_of([constant(nil), positive_integer()]),
          again_id <- one_of([constant(nil), positive_integer()]),
          result_id <- positive_integer()
        ) do
      %Facts{
        slot: %{home_state: home_state},
        week_left: 0,
        days: [],
        started_session: started_id && %{id: started_id},
        next: next_id && %Next{item: %{id: next_id}, workout: %{id: next_id}},
        again: again_id && %Next{item: %{id: again_id}, workout: %{id: again_id}},
        results: %{today: [%{id: result_id}], week: []}
      }
    end
  end

  property "a session in progress comes first, then a trained day unless another was picked for it, then the queue, then the library" do
    check all(facts <- facts_gen()) do
      state = State.derive(facts)

      cond do
        facts.started_session ->
          assert state == {:resume, facts.started_session}

        facts.slot.home_state == :done_today and facts.again ->
          assert state == {:planned, facts.again}

        facts.slot.home_state == :done_today ->
          assert state == {:done_today, facts.results}

        facts.next ->
          assert state == {:planned, facts.next}

        true ->
          assert state == :library
      end
    end
  end

  property "the weekend asks to reschedule only when more workouts are left than days" do
    check all(day <- integer(0..6), left <- integer(0..6)) do
      week_start = ~D[2025-09-01]

      facts = %Facts{
        slot: %{
          home_state: :workout_needed,
          week_start: week_start,
          slot_date: Date.add(week_start, day)
        },
        started_session: nil,
        next: nil,
        again: nil,
        week_left: left,
        days: [],
        results: %{today: [], week: []}
      }

      days = 7 - day

      if days <= 2 and left > days do
        assert State.catch_up(facts) == %{workouts: left, days: days}
      else
        assert State.catch_up(facts) == nil
      end
    end
  end
end
