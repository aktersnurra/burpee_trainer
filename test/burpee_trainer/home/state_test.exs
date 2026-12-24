defmodule BurpeeTrainer.Home.StateTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BurpeeTrainer.Home.{Facts, Next, State}

  @week_start ~D[2025-09-01]
  @session_sec 1200

  defp next(id, date),
    do: %Next{
      item: %{id: id, scheduled_on: date},
      workout: %{id: id, target_duration_sec: @session_sec}
    }

  # A week: which day is today, what each day holds, the minutes done, and whatever else Home
  # is told. `next` follows from what is planned, as the queue's order gives it.
  defp facts_gen do
    gen all(
          today <- integer(0..6),
          planned <- list_of(member_of([0, 0, 1200, 2400]), length: 7),
          {home_state, remaining} <-
            one_of([
              tuple({member_of([:done_today, :workout_needed]), integer(1..4800)}),
              tuple({member_of([:done_today, :week_complete]), constant(0)})
            ]),
          started <- one_of([constant(nil), map(positive_integer(), &%{id: &1})]),
          again? <- boolean(),
          later <- member_of([nil, next(2, Date.add(@week_start, 8))]),
          accepted? <- boolean()
        ) do
      trained_today? = home_state == :done_today
      days = planned |> Enum.with_index() |> Enum.map(&day(&1, today, trained_today?))

      %Facts{
        slot: %{
          home_state: home_state,
          week_start: @week_start,
          slot_date: Date.add(@week_start, today),
          remaining_sec: remaining
        },
        started_session: started,
        next: Enum.find_value(days, later, &(&1.planned_sec > 0 && next(1, &1.date))),
        again: if(trained_today? and again?, do: next(3, Date.add(@week_start, today))),
        days: days,
        short_week_accepted?: accepted?,
        results: %{today: [], week: []}
      }
    end
  end

  # Nothing is planned for a day that is over: it has moved on.
  defp day({_sec, offset}, today, _trained_today?) when offset < today,
    do: %{date: Date.add(@week_start, offset), done?: false, planned_sec: 0}

  defp day({sec, offset}, today, trained_today?),
    do: %{
      date: Date.add(@week_start, offset),
      done?: trained_today? and offset == today,
      planned_sec: sec
    }

  defp left(facts),
    do:
      Enum.filter(
        facts.days,
        &(not &1.done? and Date.compare(&1.date, facts.slot.slot_date) != :lt)
      )

  property "a session in progress comes first, then a trained day unless another was picked for it, then this week's queue, then an unplanned week, then what is later" do
    check all(facts <- facts_gen()) do
      state = State.derive(facts)
      this_week? = facts.next && Date.compare(facts.next.item.scheduled_on, ~D[2025-09-07]) != :gt

      cond do
        facts.started_session ->
          assert state == {:resume, facts.started_session}

        facts.slot.home_state == :done_today and facts.again ->
          assert state == {:planned, facts.again}

        facts.slot.home_state == :done_today ->
          assert state == {:done_today, facts.results}

        this_week? ->
          assert state == {:planned, facts.next}

        facts.slot.remaining_sec > 0 ->
          assert state == :unplanned

        facts.next ->
          assert state == {:planned, facts.next}

        true ->
          assert state == :library
      end
    end
  end

  property "a week is unplanned while minutes and days are left and none of the days holds a workout" do
    check all(facts <- facts_gen()) do
      assert State.unplanned?(facts) ==
               (facts.slot.remaining_sec > 0 and left(facts) != [] and
                  Enum.all?(left(facts), &(&1.planned_sec == 0)))
    end
  end

  property "Home asks only when the days left, at what they hold or a session each, cannot hold the minutes left" do
    check all(facts <- facts_gen()) do
      facts = %{facts | short_week_accepted?: false, again: nil}

      holds =
        facts
        |> left()
        |> Enum.map(&if(&1.planned_sec > 0, do: &1.planned_sec, else: @session_sec))
        |> Enum.sum()

      case State.shortfall(facts) do
        nil ->
          assert left(facts) == [] or facts.slot.remaining_sec < holds + 60

        %{left_sec: left_sec, days: days, short_sec: short_sec} ->
          assert left_sec == facts.slot.remaining_sec
          assert days == length(left(facts))
          assert short_sec == left_sec - holds
          assert short_sec >= 60
      end
    end
  end

  property "once the owner chose to finish short, Home does not ask again that week" do
    check all(facts <- facts_gen()) do
      assert State.shortfall(%{facts | short_week_accepted?: true}) == nil
    end
  end

  test "sixty minutes on Saturday do not fit two days, unless a longer workout is planned" do
    days = fn saturday ->
      for offset <- 0..6,
          do: %{
            date: Date.add(@week_start, offset),
            done?: offset == 0,
            planned_sec: if(offset == 5, do: saturday, else: 0)
          }
    end

    facts = %Facts{
      slot: %{
        home_state: :workout_needed,
        week_start: @week_start,
        slot_date: ~D[2025-09-06],
        remaining_sec: 3600
      },
      started_session: nil,
      next: nil,
      again: nil,
      days: days.(1200),
      short_week_accepted?: false,
      results: %{today: [], week: []}
    }

    assert State.shortfall(facts) == %{left_sec: 3600, days: 2, short_sec: 1200}
    assert State.shortfall(%{facts | days: days.(2400)}) == nil
  end

  test "another workout picked for a trained day counts towards the minutes left" do
    sunday_left =
      for offset <- 0..6,
          do: %{date: Date.add(@week_start, offset), done?: offset == 5, planned_sec: 0}

    facts = %Facts{
      slot: %{
        home_state: :done_today,
        week_start: @week_start,
        slot_date: ~D[2025-09-06],
        remaining_sec: 2400
      },
      started_session: nil,
      next: nil,
      again: nil,
      days: sunday_left,
      short_week_accepted?: false,
      results: %{today: [], week: []}
    }

    assert %{short_sec: 1200} = State.shortfall(facts)
    assert State.shortfall(%{facts | again: next(1, ~D[2025-09-06])}) == nil
  end

  property "planning by hand goes through the free days in turn and stops when the minutes are planned" do
    check all(facts <- facts_gen(), after_offset <- integer(-1..6)) do
      after_day = Date.add(@week_start, after_offset)
      free = facts |> left() |> Enum.filter(&(&1.planned_sec == 0)) |> Enum.map(& &1.date)
      planned = facts |> left() |> Enum.map(& &1.planned_sec) |> Enum.sum()

      case State.next_to_plan(facts, after_day) do
        nil ->
          assert free == [] or planned >= facts.slot.remaining_sec

        day ->
          assert planned < facts.slot.remaining_sec
          assert day == (Enum.find(free, &(Date.compare(&1, after_day) == :gt)) || hd(free))
      end
    end
  end
end
