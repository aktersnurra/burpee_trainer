defmodule BurpeeTrainer.Home.State do
  @moduledoc """
  Pure: facts to the one thing Home shows. A session in progress comes first, then a day
  already trained (unless the owner picked another workout for it), then this week's next
  planned item. A week with minutes and days left and nothing planned is `:unplanned`: Home
  asks for it to be planned, by hand or with the coach. After that comes what is planned for
  a later week, and with nothing at all the library.

  `shortfall/1` says when the week's minutes no longer fit its days, for Home to ask whether
  to replan or finish short. `next_to_plan/2` walks the days when the owner plans by hand.
  """

  alias BurpeeTrainer.Coach.Policy.Week
  alias BurpeeTrainer.Home.{Facts, Next}

  @type t ::
          {:resume, map()}
          | {:done_today, map()}
          | {:planned, Next.t()}
          | :unplanned
          | :library

  @type shortfall :: %{left_sec: pos_integer(), days: pos_integer(), short_sec: pos_integer()}

  @spec derive(Facts.t()) :: t()
  def derive(%Facts{started_session: %{} = session}), do: {:resume, session}

  def derive(%Facts{slot: %{home_state: :done_today}, again: %Next{} = again}),
    do: {:planned, again}

  def derive(%Facts{slot: %{home_state: :done_today}, results: results}),
    do: {:done_today, results}

  def derive(%Facts{next: next} = facts) do
    cond do
      unplanned?(facts) and not this_week?(next, facts) -> :unplanned
      next -> {:planned, next}
      true -> :library
    end
  end

  defp this_week?(nil, _facts), do: false

  defp this_week?(%Next{item: item}, %Facts{slot: %{week_start: week_start}}),
    do: Date.diff(item.scheduled_on, week_start) < 7

  @doc "Whether minutes and days are left this week and none of those days holds a workout."
  @spec unplanned?(Facts.t()) :: boolean()
  def unplanned?(%Facts{slot: %{remaining_sec: remaining}} = facts) do
    days = days_left(facts)
    remaining > 0 and days != [] and Enum.all?(days, &(&1.planned_sec == 0))
  end

  @doc """
  When the minutes left are more than the days left hold: each day at what is planned for it,
  a day with nothing planned at one session. Nil when they fit, when no day is left, and once
  the owner chose to finish the week short.
  """
  @spec shortfall(Facts.t()) :: shortfall() | nil
  def shortfall(%Facts{short_week_accepted?: true}), do: nil

  def shortfall(%Facts{slot: %{remaining_sec: remaining}} = facts) do
    days = days_left(facts)
    short = remaining - again_sec(facts) - Enum.sum_by(days, &holds/1)

    # Home speaks in minutes, so less than one is not short.
    if days != [] and short >= 60,
      do: %{left_sec: remaining, days: length(days), short_sec: short}
  end

  defp holds(%{planned_sec: 0}), do: Week.session_sec()
  defp holds(%{planned_sec: seconds}), do: seconds

  # A trained day is no longer one of the days left, but another workout picked for it counts.
  defp again_sec(%Facts{slot: %{home_state: :done_today}, again: %Next{} = again}),
    do: Next.duration_sec(again)

  defp again_sec(_facts), do: 0

  @doc """
  The day to plan after `after_day`, when the owner plans the week by hand: the next day left
  with nothing planned, else the first one. Nil once the minutes left are planned or every
  day left holds a workout.
  """
  @spec next_to_plan(Facts.t(), Date.t()) :: Date.t() | nil
  def next_to_plan(%Facts{slot: %{remaining_sec: remaining}} = facts, %Date{} = after_day) do
    days = days_left(facts)
    free = for %{planned_sec: 0, date: date} <- days, do: date

    if Enum.sum_by(days, & &1.planned_sec) < remaining,
      do: Enum.find(free, List.first(free), &(Date.compare(&1, after_day) == :gt))
  end

  @doc "The days a workout can still be planned for: today, unless it is trained, to Sunday."
  @spec days_left(Facts.t()) :: [BurpeeTrainer.WeekWindow.day()]
  def days_left(%Facts{days: days, slot: %{slot_date: today}}),
    do: Enum.filter(days, &(not &1.done? and Date.compare(&1.date, today) != :lt))
end
