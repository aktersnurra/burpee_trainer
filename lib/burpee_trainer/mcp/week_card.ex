defmodule BurpeeTrainer.Mcp.WeekCard do
  @moduledoc """
  What the week card in Claude shows, as data: the week's minutes against its target, the
  sessions done and the workouts queued for the rest of it, and the next queued workout
  with its path, as its own card has it. `build/1` is pure and decides nothing.
  See docs/specs/2026-12-08-workout-card-design.md.
  """

  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Policy
  alias BurpeeTrainer.{History, Home, UserTime, WeekWindow, Workouts}
  alias BurpeeTrainer.Mcp.WorkoutCard
  alias BurpeeTrainer.Workouts.WorkoutPlan

  @type entry :: %{
          required(:date) => Date.t(),
          required(:burpee_type) => atom(),
          required(:duration_sec) => non_neg_integer(),
          optional(:id) => pos_integer()
        }

  @type facts :: %{
          week_start: Date.t(),
          today: Date.t(),
          target_sec: non_neg_integer(),
          completed_sec: non_neg_integer(),
          streak_weeks: non_neg_integer(),
          done: [entry()],
          planned: [entry()],
          next: map() | nil
        }

  @doc "The card's payload for the owner's week. `base_url` is the app's."
  @spec payload(Scope.t(), DateTime.t(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def payload(%Scope{user: user} = scope, %DateTime{} = now, base_url) do
    with {:ok, slot} <- Policy.required_slot(scope, now),
         {:ok, weeks} <- History.weeks(Workouts.list_sessions(scope), user, now, "all") do
      planned = Home.planned(scope, slot.week_start)

      {:ok,
       build(%{
         week_start: slot.week_start,
         today: slot.slot_date,
         target_sec: slot.weekly_target_sec,
         completed_sec: slot.completed_sec,
         streak_weeks: History.streak(weeks),
         done: Enum.map(WeekWindow.this_week(scope), &done(&1, user.timezone)),
         planned: Enum.map(planned, &planned/1),
         next: next(scope, planned, Date.add(slot.week_start, 6), now, base_url)
       })}
    else
      {:error, _} -> {:error, "the week is not available: the athlete's timezone is not known"}
    end
  end

  @doc "The payload from loaded facts. `planned` are the queue's planned items from the week's first day on, in its order."
  @spec build(facts()) :: map()
  def build(facts) do
    week_end = Date.add(facts.week_start, 6)

    queued =
      facts.planned
      |> Enum.filter(&(Date.compare(&1.date, week_end) != :gt))
      |> Enum.sort_by(& &1.date, Date)

    %{
      "week" => %{
        "start" => Date.to_iso8601(facts.week_start),
        "today" => Date.to_iso8601(facts.today),
        "minutes_done" => div(facts.completed_sec, 60),
        "minutes_target" => div(facts.target_sec, 60),
        "streak_weeks" => facts.streak_weeks
      },
      "sessions" =>
        Enum.map(facts.done, &encode(&1, "done")) ++ Enum.map(queued, &encode(&1, "queued")),
      "next" => facts.next
    }
  end

  defp encode(entry, status),
    do: %{
      "status" => status,
      "date" => Date.to_iso8601(entry.date),
      "burpee_type" => to_string(entry.burpee_type),
      "minutes" => div(entry.duration_sec, 60),
      "id" => Map.get(entry, :id)
    }

  defp done(session, timezone) do
    date =
      case UserTime.local_date(session.completed_at, timezone) do
        {:ok, date} -> date
        _ -> DateTime.to_date(session.completed_at)
      end

    %{date: date, burpee_type: session.burpee_type, duration_sec: session.duration_sec}
  end

  defp planned(%Home.Next{item: item, workout: workout}),
    do: %{
      id: item.id,
      date: item.scheduled_on,
      burpee_type: workout.burpee_type,
      duration_sec: duration_sec(workout)
    }

  defp duration_sec(%WorkoutPlan{target_duration_sec: sec}), do: sec
  defp duration_sec(%{duration_sec: sec}), do: sec

  # The week's next queued workout the app can draw a path for: a video has none.
  defp next(scope, planned, week_end, now, base_url) do
    planned
    |> Enum.filter(&(Date.compare(&1.item.scheduled_on, week_end) != :gt))
    |> Enum.find_value(fn %Home.Next{item: item} ->
      case WorkoutCard.payload(scope, item.id, now, base_url) do
        {:ok, card} -> card
        {:error, _} -> nil
      end
    end)
  end
end
