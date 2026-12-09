defmodule BurpeeTrainer.Home.State do
  @moduledoc """
  Pure: facts to the one thing Home shows. A session in progress comes first, then a day
  already trained, then the next planned item; with nothing planned Home offers the library.
  `catch_up/1` says when the weekend holds more workouts than days.
  """

  alias BurpeeTrainer.Home.{Facts, Next}

  @type t ::
          {:resume, map()}
          | {:done_today, map()}
          | {:planned, Next.t()}
          | :library

  @spec derive(Facts.t()) :: t()
  def derive(%Facts{started_session: %{} = session}), do: {:resume, session}

  def derive(%Facts{slot: %{home_state: :done_today}, results: results}),
    do: {:done_today, results}

  def derive(%Facts{next: %Next{} = next}), do: {:planned, next}
  def derive(%Facts{}), do: :library

  @doc """
  On the last two days of the week, with more workouts still planned than days left: how
  many of each, for Home to ask whether to reschedule. Nothing stops the owner starting anyway.
  """
  @spec catch_up(Facts.t()) :: %{workouts: pos_integer(), days: 1..2} | nil
  def catch_up(%Facts{slot: %{week_start: week_start, slot_date: today}, week_left: left}) do
    days = 7 - Date.diff(today, week_start)
    if days <= 2 and left > days, do: %{workouts: left, days: days}
  end

  @spec primary_action(t()) :: :resume | :start | :choose | :insights
  def primary_action({:resume, _}), do: :resume
  def primary_action({:planned, _}), do: :start
  def primary_action(:library), do: :choose
  def primary_action({:done_today, _}), do: :insights
end
