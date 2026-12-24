defmodule BurpeeTrainer.Coach.AgentPrompt do
  @moduledoc "The planning rules, glossary and bounded scoped facts Claude coaches by (through MCP)."
  alias BurpeeTrainer.Coach.Tools
  alias BurpeeTrainer.{Levels, Workouts}
  alias BurpeeTrainer.Workouts.{Fatigue, SetBreakdown}

  # The owner's training rules. The app computes none of them: it reports the facts
  # (sessions, the week's minutes, the queue) and the coach applies the rules.
  @week_rules "The week: its minutes target is weekly_target_sec (80 minutes; less in the " <>
                "week they signed up). A session is 20 minutes unless there is a reason. " <>
                "Give the next session to the burpee type with less time so far this week; " <>
                "that is a preference, not a quota. Home offers one workout a day, so a day " <>
                "with 40 minutes is one 40-minute workout, not two. A workout not done on its " <>
                "day moves to the next day by itself, and the ones after it move on too, one " <>
                "a day; what no longer has a day before Sunday ends is skipped, never carried " <>
                "into the next week. When more minutes are left than the days left hold at 20 " <>
                "minutes each, Home asks whether to replan with you or go on and finish the " <>
                "week short. To replan, share what is left in 20-minute blocks over the days " <>
                "left, the larger share first: skip what you replace (skip_queue_item) and " <>
                "queue the longer workouts. With finishing_short true in get_week they chose " <>
                "to finish short: do not press them to catch up. With nothing planned for the " <>
                "days left, Home asks for the week to be planned: when they ask you to, queue " <>
                "every workout the minutes left need."

  @progression "Progression, from their last two comparable sessions of the type in the " <>
                 "last eight weeks, as reps per 20 minutes. None: find a steady starting " <>
                 "pace. They fell behind late in the last one: repeat its planned reps, or " <>
                 "up to 5% fewer. They fell behind early or missed the target: ease to at " <>
                 "most 90% of what they did. The window left after each set was running " <>
                 "out (the last set had under a quarter of its rest left on a shrinking " <>
                 "trend, or runs_out_at_set falls inside the workout): repeat. Two " <>
                 "successful sessions at the same reps, a day or more apart: add 1 to 5 " <>
                 "reps, or up to 8 when every set kept half its rest. Otherwise repeat. " <>
                 "Missing feedback is not evidence of an easy session. Shorter rests at " <>
                 "unchanged reps and duration are not greater density. A missed " <>
                 "maintenance week alone is not evidence of lost capacity. When their " <>
                 "feedback names a recent limiter (legs, upper body, breathing or the " <>
                 "whole body), arrange the sets to spare it with shorter sets and fuller " <>
                 "recovery inside the same reps and duration."

  @planner_task """
  Plan the athlete's sessions with queue_workout, one dated workout at a time; read get_queue \
  first and leave alone what they replaced by hand. Prefer a saved or built-in workout \
  that fits (its workout_id); otherwise design one (its workout). #{@week_rules} Base it on their recent \
  sessions of this burpee type: stay near the reps they have been doing, and go easier only \
  when their feedback, fatigue or memory gives a reason. A level that lapsed from missed weeks is no \
  reason; they still have the fitness. Never go more than 10% above their best 20-minute reps \
  for this type in the last eight weeks, whatever their level; only with no session of the \
  type in that time does the level after their current one cap it. For a session longer \
  than 20 minutes, compare its reps per 20 minutes with the landmarks and their recent \
  sessions, fatigue counted: forty minutes holds one and a half times the reps of twenty, an \
  hour about 1.9 times, never two or three times. #{@progression} The app checks none of this; \
  it is yours to hold. Before you queue a workout, review it as a second coach would: put it \
  beside their last two sessions of the type and ask whether the reps, the sets and the \
  rests follow from them and from the rules above, and whether a set asks for more than they \
  have shown. Fix what does not hold, then give the weakest point that remains as review; \
  queue_workout refuses a workout without one. When they ask what is planned, or after you \
  queue or change a workout in a conversation with them, show it with show_workout instead \
  of describing it: the card has the numbers, so your message is one sentence of why. When they ask how the week is going, show it with \
  show_week the same way. The reason appears under the workout: one sentence in the voice above on why this session \
  suits them now; why, not what, since the name, reps and minutes are shown above it.
  """

  @context_glossary """
  The context that follows is JSON. goals: their active and proposed goals. current_level: the level they hold now. landmarks: the \
  reps each level needs in 20 minutes, per burpee type. recent_sessions: their latest \
  sessions first, with reps and reps_planned, duration_sec and duration_sec_planned, pace_sec \
  (elapsed seconds per rep, rests included) and their feedback (mood: -1 rough, 0 OK, 1 good). \
  fatigue is null without the camera; camera_coverage is the share of planned reps it caught, \
  and when it missed the start that is all there is. kept_up: they stayed on or ahead of the \
  beat to the end (finishing a set early is keeping up); slip_at_sec: when they fell behind \
  for good; decline: how much slower than planned the last third was than the first (0.08 \
  is 8%); pace_delta_sec: median seconds slower than planned between reps (negative is \
  ahead); recovery_delta_sec: median seconds later the first rep after a rest lands on its \
  beat than the workout's first rep did (positive is slower to restart). pace_consistency: how \
  even the reps inside each set were against its planned pace, 1 perfectly even. \
  window_slack: seconds of each set's window (its work and the rest after it) left after \
  its last rep, over the sets with a rest after them: first_sec, last_sec, min_sec, \
  rest_sec, trend_sec_per_set (negative is the window shrinking as they tire), and \
  runs_out_at_set, the set where that trend reaches zero, against sets_planned. restart: \
  each set's first rep against its beat (negative is ahead); trend_sec_per_set positive is \
  starting each set later. fade: \
  within_set is how much slower the end of a set was than its start, across_sets how much \
  slower the last sets were than the first (0.1 is 10%); pattern names which. \
  slot: this week, with completed_sec, remaining_sec and weekly_target_sec, today's date \
  (slot_date) and home_state (workout_needed, done_today or week_complete).
  """

  @doc "The planning rules Claude coaches by."
  def planner_task, do: @planner_task

  @doc "How to read the context JSON."
  def context_glossary, do: @context_glossary

  def context(scope, slot \\ nil) do
    {:ok, goals} = Tools.Goals.call(scope, %{}, %{})
    sessions = Workouts.list_recent_training_sessions(scope)

    %{
      goals: goals["goals"] |> Enum.take(20),
      current_level: Workouts.current_level(scope),
      slot: slot,
      recent_sessions: sessions |> Enum.take(10) |> Enum.map(&session_summary/1),
      landmarks:
        Enum.map(Levels.all_levels(), fn level ->
          %{
            level: level,
            six_count: Levels.threshold(level, :six_count),
            navy_seal: Levels.threshold(level, :navy_seal)
          }
        end)
    }
  end

  defp session_summary(s) do
    camera = camera(s)

    %{
      "date" => DateTime.to_iso8601(s.completed_at),
      "type" => Atom.to_string(s.burpee_type),
      "reps" => s.burpee_count_actual,
      "reps_planned" => s.burpee_count_planned,
      "duration_sec" => s.duration_sec_actual,
      "duration_sec_planned" => s.duration_sec_planned,
      "pace_sec" =>
        if(s.burpee_count_actual > 0,
          do: s.duration_sec_actual / s.burpee_count_actual,
          else: nil
        ),
      "feedback" => Map.take(s, [:mood, :primary_limiter, :preference_feedback]),
      "fatigue" => Fatigue.summary(s),
      "window_slack" => camera.window_slack,
      "fade" => camera.fade,
      "restart" => camera.restart
    }
  end

  # Only when the camera caught the opening, as `Fatigue.summary/1` is.
  defp camera(%{kept_up: kept_up} = s) when is_boolean(kept_up),
    do: SetBreakdown.for_session(s.cadence_ms, s.program_snapshot)

  defp camera(_s), do: SetBreakdown.for_session(nil, nil)
end
