defmodule BurpeeTrainer.Coach.AgentPrompt do
  @moduledoc "The planning rules, glossary and bounded scoped facts Claude coaches by (through MCP)."
  alias BurpeeTrainer.Coach.{Progression, Tools}
  alias BurpeeTrainer.{Levels, Workouts}
  alias BurpeeTrainer.Workouts.{Fatigue, SetBreakdown}

  # How the next session moves on from the last one of its type, designed or picked.
  @progression "The progression decision in context is authoritative: follow its action and " <>
                 "min_reps_per_20/max_reps_per_20 range as well as the rep ceiling. " <>
                 "It derives repeat, progress or ease from comparable completed sessions, " <>
                 "feedback and fatigue. Missing feedback is not evidence of an easy session. " <>
                 "Arrange sets and explain the evidence; do not invent a different progression " <>
                 "decision. Keep the full slot duration. Shorter rests at unchanged reps and " <>
                 "duration are not greater density. A missed maintenance week alone is not " <>
                 "evidence of lost capacity. When their feedback names a recent limiter " <>
                 "(legs, upper body, breathing or the whole body), arrange the sets to spare " <>
                 "it with shorter sets and fuller recovery inside the same reps and duration."

  @planner_task """
  Plan the athlete's sessions with queue_workout, one dated workout at a time; read get_queue \
  first and leave alone what they undid. Prefer a saved or built-in workout \
  that fits (its workout_id); otherwise design one (its workout). Base it on their recent \
  sessions of this burpee type: stay near the reps they have been doing, and go easier only \
  when their feedback, fatigue or memory gives a reason. A level that lapsed from missed weeks is no \
  reason; they still have the fitness. Never go more than 10% above their best 20-minute reps \
  for this type in the last eight weeks, whatever their level; only with no session of the \
  type in that time does the level after their current one cap it. For a session longer \
  than 20 minutes, compare its reps per 20 minutes with the landmarks and their recent \
  sessions, fatigue counted: forty minutes holds one and a half times the reps of twenty. #{@progression} The rationale appears under the workout: one sentence in the voice above on why this session \
  suits them now; why, not what, since the name, reps and minutes are shown above it. Finish with one sentence explaining your choice.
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
  slot: their next session, with its burpee_type and duration_sec; strategy catch_up means \
  today's share of missed minutes across the remaining weekend days; completed_sec, remaining_sec and \
  weekly_target_sec describe this week's training time. progression: the deterministic rate \
  decision, its reason and evidence_ids; limits are reps per 20 minutes, not total reps \
  in a longer session. slot_reps is that range as total reps for this slot, with the \
  fatigue of a longer session counted: forty minutes holds one and a half times a \
  twenty-minute session's reps, an hour about 1.9 times, never two or three times; plan \
  within it. A null maximum means establish a baseline within the rep ceiling.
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
      progression: slot && progression(scope, slot),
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

  # The decision, and its range as total reps for this slot so a longer one is never scaled
  # by hand as if fatigue did not count.
  defp progression(scope, slot) do
    decision = Progression.for_type(scope, slot.burpee_type)

    decision
    |> Map.from_struct()
    |> Map.put(:slot_reps, Progression.slot_reps(decision, slot.duration_sec))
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
