defmodule BurpeeTrainer.Queue.ShiftTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BurpeeTrainer.Queue.Shift

  @monday ~D[2026-12-07]
  @sunday ~D[2026-12-13]

  defp day(offset), do: Date.add(@monday, offset)

  # A week's planned items in the queue's order, today, and whether today is trained.
  defp week_gen do
    gen all(
          offsets <- list_of(integer(0..6), max_length: 9),
          today <- integer(0..6),
          trained_today? <- boolean()
        ) do
      planned = offsets |> Enum.sort() |> Enum.with_index(&{&2, day(&1)})
      {planned, day(today), if(trained_today?, do: day(today + 1), else: day(today))}
    end
  end

  # The planned items after the changes, in the order they were in; the dropped ones apart.
  defp apply_changes(planned, changes) do
    changes = Map.new(changes)
    moved = Enum.map(planned, fn {id, date} -> {id, Map.get(changes, id, date)} end)
    Enum.split_with(moved, fn {_id, date} -> date != :no_day_left end)
  end

  test "a missed day's workout takes the next day, and a rest day takes up the push" do
    planned = [mon: day(0), tue: day(1), thu: day(3), fri: day(4)]

    # Tuesday, with Monday missed: Tuesday's goes to Wednesday, which was free, and stops there.
    assert Shift.changes(planned, day(1), day(1), @sunday) == [mon: day(1), tue: day(2)]
  end

  test "with today already trained the missed workout waits for tomorrow" do
    assert Shift.changes([mon: day(0), wed: day(2)], day(1), day(2), @sunday) ==
             [mon: day(2), wed: day(3)]
  end

  test "what is pushed past Sunday has no day left" do
    planned = [thu: day(3), fri: day(4), sat: day(5), sun: day(6)]

    assert Shift.changes(planned, day(5), day(5), @sunday) ==
             [thu: day(5), fri: day(6), sat: :no_day_left, sun: :no_day_left]
  end

  property "nothing stays on a missed day, and the workouts keep their order" do
    check all({planned, today, first_free} <- week_gen()) do
      # Once today is trained, what is still planned for today is not missed yet and stays.
      planned = Enum.reject(planned, fn {_id, date} -> date == today and first_free != today end)

      {kept, dropped} =
        apply_changes(planned, Shift.changes(planned, today, first_free, @sunday))

      dates = Enum.map(kept, &elem(&1, 1))
      assert Enum.all?(dates, &(Date.compare(&1, today) != :lt))
      assert Enum.all?(dates, &(Date.compare(&1, @sunday) != :gt))
      assert dates == Enum.sort(dates, Date)
      # What drops off is the end of the week, never a workout in the middle.
      assert Enum.map(kept ++ dropped, &elem(&1, 0)) == Enum.map(planned, &elem(&1, 0))
    end
  end

  property "a workout drops off only when every day left holds one" do
    check all({planned, today, first_free} <- week_gen()) do
      {kept, dropped} =
        apply_changes(planned, Shift.changes(planned, today, first_free, @sunday))

      if dropped != [] do
        held = MapSet.new(kept, &elem(&1, 1))
        days = Enum.take_while(Stream.iterate(first_free, &Date.add(&1, 1)), &(&1 != day(7)))
        assert Enum.all?(days, &(&1 in held))
      end
    end
  end

  property "with nothing missed nothing moves, and moving twice is moving once" do
    check all({planned, today, first_free} <- week_gen()) do
      changes = Shift.changes(planned, today, first_free, @sunday)
      missed? = Enum.any?(planned, fn {_id, date} -> Date.compare(date, today) == :lt end)
      assert changes != [] == missed?

      {kept, _dropped} = apply_changes(planned, changes)
      assert Shift.changes(kept, today, first_free, @sunday) == []
    end
  end
end
