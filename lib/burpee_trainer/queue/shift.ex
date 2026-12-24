defmodule BurpeeTrainer.Queue.Shift do
  @moduledoc """
  Pure: what a missed day does to the rest of the week. Its workout takes the next free day,
  that day's workout the one after, and so on, a workout a day, until a day with nothing
  planned takes up the push. What is pushed past the week's end has no day left.
  """

  @type change(id) :: {id, Date.t() | :no_day_left}

  @doc """
  The items that change, with their new day. `planned` are the week's items in the queue's
  order; `first_free` is the first day a missed workout can take: `today`, or tomorrow once
  today is trained.
  """
  @spec changes([{id, Date.t()}], Date.t(), Date.t(), Date.t()) :: [change(id)] when id: term()
  def changes(planned, today, first_free, week_end) do
    {missed, ahead} =
      Enum.split_with(planned, fn {_id, date} -> Date.compare(date, today) == :lt end)

    push(missed, Enum.group_by(ahead, &elem(&1, 1)), first_free, week_end)
  end

  defp push([], _ahead, _day, _week_end), do: []

  defp push([{id, _date} | waiting] = pushed, ahead, day, week_end) do
    if Date.compare(day, week_end) == :gt do
      for {id, _date} <- pushed, do: {id, :no_day_left}
    else
      [{id, day} | push(waiting ++ Map.get(ahead, day, []), ahead, Date.add(day, 1), week_end)]
    end
  end
end
