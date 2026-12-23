defmodule BurpeeTrainer.Mcp.WorkoutCard do
  @moduledoc """
  What the workout card in Claude shows for one queue item, as data: the item, its sets, the
  last comparable session, and the path of reps per session toward the goal. The card and
  the model get the same payload; `build/1` is pure and decides nothing.
  See docs/specs/2026-12-08-workout-card-design.md.
  """

  import Ecto.Query

  alias BurpeeTrainer.Accounts
  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Goals
  alias BurpeeTrainer.Goals.Goal
  alias BurpeeTrainer.Queue
  alias BurpeeTrainer.Queue.Item
  alias BurpeeTrainer.{Repo, UserTime, Workouts}
  alias BurpeeTrainer.Workouts.{Shape, WorkoutPlan, WorkoutSession}

  # Without a goal the path looks back this far.
  @lookback_days 56
  # A session this close to the workout's length is the same length.
  @same_length_sec 10

  @type session :: %{
          date: Date.t(),
          reps: non_neg_integer(),
          planned_reps: non_neg_integer() | nil,
          set_reps: [pos_integer()] | nil
        }

  @type facts :: %{
          item: Item.t(),
          today: Date.t(),
          week_start: Date.t(),
          url: String.t(),
          name: String.t(),
          definition: map(),
          sessions: [session()],
          since: Date.t(),
          goal: %{from: {Date.t(), pos_integer()}, to: {Date.t(), pos_integer()}} | nil,
          done_reps: non_neg_integer() | nil,
          start: %{String.t() => boolean()}
        }

  @doc "The card's payload for one of the owner's queue items. `base_url` is the app's."
  @spec payload(Scope.t(), pos_integer(), DateTime.t(), String.t()) ::
          {:ok, map()} | {:error, String.t()}
  def payload(%Scope{user: user} = scope, id, %DateTime{} = now, base_url) when is_integer(id) do
    with {:ok, %Item{workout: {:plan, plan_id}} = item} <- Queue.fetch(scope, id),
         {:ok, context} <- UserTime.context(user, now) do
      plan = Repo.get!(WorkoutPlan, plan_id)
      goal = goal(scope, plan)
      since = if goal, do: elem(goal.from, 0), else: Date.add(item.scheduled_on, -@lookback_days)

      {:ok,
       build(%{
         item: item,
         today: context.date,
         week_start: context.week_start,
         url: "#{base_url}/w/#{item.id}",
         name: plan.name,
         definition: plan.definition_json,
         sessions: sessions(scope, plan, item.scheduled_on, context.timezone),
         since: since,
         goal: goal,
         done_reps: done_reps(item),
         start: Accounts.start_choices(scope)
       })}
    else
      {:ok, %Item{workout: {:video, _}}} ->
        {:error, "queue item #{id} is a video, which has no card; link to it as /w/#{id}"}

      {:error, %Queue.Error{}} ->
        {:error, "no queue item #{id} in the athlete's queue"}

      {:error, _} ->
        {:error, "the athlete's timezone is not known"}
    end
  end

  @doc "The payload from loaded facts. `sessions` are the comparable ones before the item's day, latest first."
  @spec build(facts()) :: map()
  def build(%{item: %Item{} = item, definition: definition} = facts) do
    previous = List.first(facts.sessions)
    sets = sets(definition["events"])
    was = was(sets, previous)

    %{
      "item" => %{
        "id" => item.id,
        "date" => Date.to_iso8601(item.scheduled_on),
        "today" => Date.to_iso8601(facts.today),
        "week_start" => Date.to_iso8601(facts.week_start),
        "status" => status(item.status),
        "done_reps" => facts.done_reps,
        "url" => facts.url
      },
      "workout" => %{
        "name" => facts.name,
        "burpee_type" => definition["burpee_type"],
        "duration_sec" => definition["target_duration_sec"],
        "reps" => sets |> Enum.map(& &1["reps"]) |> Enum.sum(),
        "sets" => Enum.zip_with(sets, was, &Map.put(&1, "was", &2)),
        "lines" => definition |> Shape.lines() |> Enum.map(&encode_line/1)
      },
      "previous" => previous && encode_previous(previous),
      "path" => %{
        "points" =>
          facts.sessions
          |> Enum.filter(&(Date.compare(&1.date, facts.since) != :lt))
          |> Enum.reverse()
          |> Enum.map(&%{"date" => Date.to_iso8601(&1.date), "reps" => &1.reps}),
        "goal" => facts.goal && encode_goal(facts.goal)
      },
      "start" => facts.start
    }
  end

  # The sets as Home writes them, equal neighbours on one line.
  defp encode_line(line),
    do: %{
      "count" => line.count,
      "sets" => Shape.sets_label(line),
      "every" => Shape.every_label(line),
      "rest" => line.rest_sec && Shape.clock(line.rest_sec)
    }

  defp status({:done, _session_id}), do: "done"
  defp status(status), do: Atom.to_string(status)

  # Each set with its work and the rest after it, in whole seconds; the last has no rest
  # unless the workout ends on one.
  defp sets(events) do
    events
    |> Enum.reduce([], fn
      %{"kind" => "work", "reps" => reps, "sec_per_rep" => sec_per_rep}, sets ->
        [%{"reps" => reps, "work_sec" => round(reps * sec_per_rep), "rest_sec" => nil} | sets]

      %{"kind" => "rest", "duration_sec" => seconds}, [set | sets] ->
        [Map.update!(set, "rest_sec", &((&1 || 0) + seconds)) | sets]

      _leading_rest, [] ->
        []
    end)
    |> Enum.reverse()
    |> Enum.map(&Map.update!(&1, "rest_sec", fn rest -> rest && round(rest) end))
  end

  # A set is compared with the same set last time only when both workouts have as many sets.
  defp was(sets, %{set_reps: set_reps})
       when is_list(set_reps) and length(set_reps) == length(sets),
       do: set_reps

  defp was(sets, _previous), do: List.duplicate(nil, length(sets))

  defp encode_previous(previous) do
    %{
      "date" => Date.to_iso8601(previous.date),
      "reps" => previous.reps,
      "planned_reps" => previous.planned_reps,
      "set_reps" => previous.set_reps
    }
  end

  defp encode_goal(%{from: {from_date, from_reps}, to: {to_date, to_reps}}) do
    %{
      "from" => %{"date" => Date.to_iso8601(from_date), "reps" => from_reps},
      "to" => %{"date" => Date.to_iso8601(to_date), "reps" => to_reps}
    }
  end

  # A goal is reps in a 20-minute session, so only a workout of that length is on its path.
  defp goal(scope, %WorkoutPlan{} = plan) do
    with true <- plan.target_duration_sec in Goal.session_duration_sec(),
         %Goal{} = goal <- Goals.get_active_goal(scope, plan.burpee_type) do
      %{
        from: {goal.date_baseline, goal.burpee_count_baseline},
        to: {goal.date_target, goal.burpee_count_target}
      }
    else
      _ -> nil
    end
  end

  defp sessions(scope, %WorkoutPlan{} = plan, %Date{} = before, timezone) do
    sessions =
      scope
      |> Workouts.list_sessions(plan.burpee_type)
      |> Enum.filter(fn session ->
        session.tags != "warmup" and
          abs(
            (session.duration_sec_planned || session.duration_sec_actual) -
              plan.target_duration_sec
          ) <= @same_length_sec
      end)

    set_reps = set_reps(sessions)

    for session <- sessions,
        {:ok, date} = UserTime.local_date(session.completed_at, timezone),
        Date.compare(date, before) == :lt do
      %{
        date: date,
        reps: session.burpee_count_actual,
        planned_reps: session.burpee_count_planned,
        set_reps: set_reps[session.plan_id]
      }
    end
  end

  # The planned reps of each set, by the plan a session ran.
  defp set_reps(sessions) do
    ids = sessions |> Enum.map(& &1.plan_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    from(plan in WorkoutPlan, where: plan.id in ^ids, select: {plan.id, plan.definition_json})
    |> Repo.all()
    |> Map.new(fn {id, definition} ->
      {id, for(%{"kind" => "work", "reps" => reps} <- definition["events"], do: reps)}
    end)
  end

  defp done_reps(%Item{status: {:done, session_id}}),
    do:
      Repo.one(
        from s in WorkoutSession, where: s.id == ^session_id, select: s.burpee_count_actual
      )

  defp done_reps(%Item{}), do: nil
end
