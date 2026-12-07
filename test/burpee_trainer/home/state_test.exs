defmodule BurpeeTrainer.Home.StateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BurpeeTrainer.Home.{Facts, Next, State}

  defp facts_gen do
    gen all(
          home_state <- member_of([:workout_needed, :done_today, :week_complete]),
          started_id <- one_of([constant(nil), positive_integer()]),
          next_id <- one_of([constant(nil), positive_integer()]),
          result_id <- positive_integer()
        ) do
      %Facts{
        slot: %{home_state: home_state},
        started_session: started_id && %{id: started_id},
        next: next_id && %Next{item: %{id: next_id}, workout: %{id: next_id}},
        results: %{today: [%{id: result_id}], week: []},
        agent: nil
      }
    end
  end

  property "a session in progress comes first, then a trained day, then the queue, then the library" do
    check all(facts <- facts_gen()) do
      state = State.derive(facts)

      cond do
        facts.started_session ->
          assert state == {:resume, facts.started_session}

        facts.slot.home_state == :done_today ->
          assert state == {:done_today, facts.results}

        facts.next ->
          assert state == {:planned, facts.next}

        true ->
          assert state == :library
      end

      assert State.primary_action(state) in [:resume, :start, :choose, :insights]
    end
  end
end
