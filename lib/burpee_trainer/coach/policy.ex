defmodule BurpeeTrainer.Coach.Policy do
  @moduledoc """
  The week's facts: its target, the minutes done and left, and whether today is trained.
  It picks nothing; what to train next is the coach's to decide.
  """

  import Ecto.Query

  alias BurpeeTrainer.Accounts.{Scope, User}
  alias BurpeeTrainer.Coach.AuthoritativeSession
  alias BurpeeTrainer.Coach.Policy.Week
  alias BurpeeTrainer.{Repo, UserTime}
  alias BurpeeTrainer.Workouts.{Error, WorkoutSession}

  @type slot :: %{
          slot_date: Date.t(),
          local_date: Date.t(),
          week_start: Date.t(),
          weekly_target_sec: pos_integer(),
          completed_sec: non_neg_integer(),
          remaining_sec: non_neg_integer(),
          home_state: :week_complete | :done_today | :workout_needed
        }

  @spec required_slot(Scope.t(), DateTime.t()) :: {:ok, slot()} | {:error, Error.t()}
  def required_slot(%Scope{user: %User{id: user_id} = user}, %DateTime{} = now) do
    with {:ok, context} <- UserTime.context(user, now),
         {:ok, week_start_utc, _week_end_utc} <- UserTime.week_bounds_utc(context),
         {:ok, signed_up_on} <- UserTime.local_date(user.inserted_at, context.timezone) do
      week = Week.new(signed_up_on, context.week_start)
      sessions = completed_sessions(user_id, week_start_utc, now)
      completed_sec = Enum.reduce(sessions, 0, &(&2 + credited_duration(&1)))

      completed_today? =
        Enum.any?(sessions, &(local_date(&1, context.timezone) == context.date))

      home_state =
        cond do
          completed_today? -> :done_today
          completed_sec >= week.target_sec -> :week_complete
          true -> :workout_needed
        end

      {:ok,
       %{
         slot_date: context.date,
         local_date: context.date,
         week_start: context.week_start,
         weekly_target_sec: week.target_sec,
         completed_sec: completed_sec,
         remaining_sec: max(week.target_sec - completed_sec, 0),
         home_state: home_state
       }}
    else
      _invalid_timezone -> {:error, Error.new(:invalid_timezone)}
    end
  end

  defp completed_sessions(user_id, since, now) do
    from(session in WorkoutSession,
      where:
        session.user_id == ^user_id and session.state == :completed and
          session.completed_at >= ^since and session.completed_at <= ^now
    )
    |> Repo.all()
    |> Enum.filter(&AuthoritativeSession.authoritative?/1)
  end

  @doc "How much of the week's target a session meets: its time, and none for a warmup."
  @spec credited_duration(WorkoutSession.t()) :: non_neg_integer()
  def credited_duration(%WorkoutSession{tags: "warmup"}), do: 0

  def credited_duration(%WorkoutSession{duration_sec_actual: duration})
      when is_integer(duration), do: max(duration, 0)

  def credited_duration(_session), do: 0

  defp local_date(session, timezone) do
    case UserTime.local_date(session.completed_at, timezone) do
      {:ok, date} -> date
      _invalid -> nil
    end
  end
end
