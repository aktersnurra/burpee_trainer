defmodule BurpeeTrainer.WeekWindow do
  @moduledoc "This week's training so far: its counted sessions in order. Warmups do not count."

  alias BurpeeTrainer.{UserTime, Workouts}
  alias BurpeeTrainer.Accounts.Scope

  @type item :: %{
          status: :done,
          burpee_type: atom(),
          completed_at: DateTime.t(),
          duration_sec: non_neg_integer()
        }

  @doc "This week's window for `scope`: its completed sessions since the local week began."
  @spec this_week(Scope.t()) :: [item()]
  def this_week(%Scope{} = scope),
    do: scope |> Workouts.list_sessions_since(week_start_utc(scope)) |> lay_out()

  @type day :: %{date: Date.t(), done?: boolean(), planned_sec: non_neg_integer()}

  @doc """
  The week's seven days from `week_start`: whether each was trained (`done`, the dates of its
  counted sessions) and the seconds still planned on it (`planned`, dates and seconds). What
  falls outside the week is left out.
  """
  @spec days(Date.t(), [Date.t()], [{Date.t(), non_neg_integer()}]) :: [day()]
  def days(%Date{} = week_start, done, planned) do
    for offset <- 0..6 do
      date = Date.add(week_start, offset)

      %{
        date: date,
        done?: date in done,
        planned_sec: Enum.sum(for {^date, seconds} <- planned, do: seconds)
      }
    end
  end

  @doc "When the scope's local week began, in UTC; a week ago when its timezone is unknown."
  @spec week_start_utc(Scope.t()) :: DateTime.t()
  def week_start_utc(%Scope{user: user}) do
    now = DateTime.utc_now()

    with {:ok, context} <- UserTime.context(user, now),
         {:ok, week_start, _week_end} <- UserTime.week_bounds_utc(context) do
      week_start
    else
      _ -> DateTime.add(now, -7, :day)
    end
  end

  @spec lay_out([map()]) :: [item()]
  def lay_out(week_sessions) do
    week_sessions
    |> Enum.reject(&(Map.get(&1, :tags) == "warmup"))
    |> Enum.filter(&(is_integer(&1.duration_sec_actual) and &1.duration_sec_actual > 0))
    |> Enum.sort_by(& &1.completed_at, DateTime)
    |> Enum.map(
      &%{
        status: :done,
        burpee_type: &1.burpee_type,
        completed_at: &1.completed_at,
        duration_sec: &1.duration_sec_actual
      }
    )
  end
end
