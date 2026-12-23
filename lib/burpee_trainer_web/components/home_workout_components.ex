defmodule BurpeeTrainerWeb.HomeWorkoutComponents do
  @moduledoc "Home: the week's days, the next workout with its sets, and the library's sheet."

  use BurpeeTrainerWeb, :html

  alias BurpeeTrainer.Coach.Provider
  alias BurpeeTrainer.Workouts.{Shape, WorkoutPlan}
  alias BurpeeTrainerWeb.Fmt

  @doc "Opens the library's sheet over whichever screen is showing."
  def open_chooser do
    JS.set_attribute({"inert", ""}, to: "#home-page, #history-page")
    |> JS.remove_attribute("hidden", to: "#home-alternatives-panel")
    |> JS.focus(to: "#home-chooser-close")
    |> JS.push("open_chooser")
  end

  @doc "Closes the library's sheet; the focus returns to the bar's button for it."
  def close_chooser do
    hide_chooser()
    |> JS.focus(to: "#nav-workouts")
    |> JS.push("close_chooser")
  end

  @doc "Puts the sheet away in the browser alone, when what follows closes it on the server."
  def hide_chooser do
    JS.set_attribute({"hidden", ""}, to: "#home-alternatives-panel")
    |> JS.remove_attribute("inert", to: "#home-page, #history-page")
  end

  attr(:slot, :map, required: true)
  attr(:days, :list, required: true, doc: "`WeekWindow.days/3`")

  attr(:arrival, :any,
    default: nil,
    doc: "a `HomeArrival`: the day of the session just saved pops its tick in"
  )

  # The week: a letter a day, a tick under a day trained, the minutes under a day planned, and
  # the minutes done of the target.
  def week_progress(assigns) do
    ~H"""
    <div id="home-week-progress" class="week">
      <ol class="week-days" aria-label="This week">
        <li
          :for={day <- @days}
          id={"home-week-day-#{Date.day_of_week(day.date)}"}
          class={["week-day", day.date == @slot.slot_date && "week-day-today"]}
          data-done={day.done? && "true"}
          aria-current={day.date == @slot.slot_date && "date"}
        >
          <span aria-hidden="true">{day.date |> Calendar.strftime("%a") |> String.first()}</span>
          <span class="week-day-mark" aria-hidden="true">
            <.icon
              :if={day.done?}
              name="hero-check"
              class={["size-4", @arrival && @arrival.date == day.date && "week-day-arrived"]}
            />
            <span :if={!day.done? and day.planned_sec > 0}>{div(day.planned_sec, 60)}</span>
          </span>
          <span class="sr-only">{day_said(day)}</span>
        </li>
      </ol>
      <p id="home-week-duration" class="week-minutes">
        <b>{div(@slot.completed_sec, 60)}</b> of {div(@slot.weekly_target_sec, 60)} min
      </p>
    </div>
    """
  end

  defp day_said(day) do
    said =
      cond do
        day.done? -> "trained"
        day.planned_sec > 0 -> "#{div(day.planned_sec, 60)} minutes planned"
        true -> "nothing planned"
      end

    "#{Calendar.strftime(day.date, "%A")}, #{said}"
  end

  attr(:expanded?, :boolean, required: true)
  attr(:coaches, :list, required: true)
  attr(:home_next, :any, required: true, doc: "the `Home.Next` shown")
  attr(:catch_up, :any, required: true, doc: "`Home.State.catch_up/1`")
  attr(:today, Date, required: true)

  # The next workout: its day, name and total, why, and one line for each kind of set. A
  # workout with no reason shows its sets at once; else a tap on the title opens them.
  def workspace(assigns) do
    lines = lines(assigns.home_next.workout)

    assigns =
      assign(assigns, lines: lines, expandable?: lines != [] and assigns.home_next.item.reason)

    ~H"""
    <section id="home-ready-recommendation" class="home-next">
      <%!-- More workouts than weekend days: a way to the coach, and play still starts this one. --%>
      <p :if={@catch_up} id="home-catch-up" class="home-catch-up">
        {catch_up_label(@catch_up)}
        <a
          id="home-reschedule"
          href={Provider.chat_url(hd(@coaches), reschedule_prompt(@catch_up))}
          target="_blank"
          rel="noopener"
          class="home-inline-link"
          aria-label={"Reschedule with #{Provider.name(hd(@coaches))}: opens #{Provider.name(hd(@coaches))} with the week named"}
        >
          Reschedule
        </a>
      </p>
      <div class="home-title-block">
        <%!-- The day is always named, so tomorrow's workout cannot pass for today's. --%>
        <p id="home-next-day" class="home-quiet">{day_name(@home_next.item.scheduled_on, @today)}</p>
        <h1 id="home-workout-name" class="home-title">{@home_next.workout.name}</h1>
        <button
          :if={@expandable?}
          id="home-summary"
          type="button"
          phx-click="toggle_summary"
          class="home-total"
          aria-expanded={to_string(@expanded?)}
          aria-controls="home-expansion-content"
        >
          {totals(@home_next.workout)}<span class="sr-only">, sets</span>
          <.icon name="hero-chevron-down-mini" class="size-4 home-total-chevron" />
        </button>
        <p :if={!@expandable?} id="home-total" class="home-total">{totals(@home_next.workout)}</p>
      </div>
      <%!-- Who queued it and why; a workout picked by hand has neither. --%>
      <p :if={@home_next.item.reason} id="home-queue-reason" class="home-reason">
        {@home_next.item.reason}
        <span id="home-queue-agent" class="home-quiet">{agent(@home_next.item.source)}</span>
      </p>
      <div
        :if={@lines != []}
        id="home-expansion"
        class="home-expansion"
        data-open={to_string(@expanded? or !@expandable?)}
      >
        <div
          id="home-expansion-content"
          class="home-expansion-content"
          inert={@expandable? && !@expanded?}
          aria-hidden={to_string(!!(@expandable? && !@expanded?))}
        >
          <.set_lines lines={@lines} />
        </div>
      </div>
    </section>
    """
  end

  attr(:lines, :list, required: true, doc: "`Shape.lines/1`")

  def set_lines(assigns) do
    ~H"""
    <table id="home-sets" class="home-sets">
      <caption class="sr-only">
        The sets in order: how many of how many reps, how often a rep starts, and the rest after each.
      </caption>
      <tbody>
        <tr :for={line <- @lines}>
          <th scope="row">{Shape.sets_label(line)}</th>
          <td>every {Shape.every_label(line)}</td>
          <td>{line.rest_sec && rest_label(line.rest_sec)}</td>
        </tr>
      </tbody>
    </table>
    """
  end

  defp rest_label(0), do: "no rest"
  defp rest_label(seconds), do: "#{Shape.clock(seconds)} rest"

  attr(:chooser_open?, :boolean, required: true)
  attr(:active_tab, :atom, required: true)
  attr(:filters_open?, :boolean, required: true)
  attr(:filters, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:alternatives_empty?, :boolean, required: true)
  attr(:alternatives_filtered_out?, :boolean, required: true)
  attr(:alternatives, :any, required: true, doc: "the stream of workouts and videos to pick")
  attr(:current_plan_id, :any, default: nil, doc: "the plan Home shows, marked in the list")

  # The library's sheet: over Home and Progress alike, opened from the bar, which stays above it.
  def chooser(assigns) do
    ~H"""
    <div
      id="home-alternatives-panel"
      class="library"
      hidden={!@chooser_open?}
      phx-hook="SheetDrag"
      data-close="#home-chooser-close"
      data-backdrop="#home-chooser-backdrop"
      role="dialog"
      aria-modal="true"
      aria-label="Choose a workout"
      phx-window-keydown={@chooser_open? && close_chooser()}
      phx-key={@chooser_open? && "Escape"}
    >
      <.focus_wrap id="home-chooser-focus">
        <%!-- On a phone the list is a sheet: its grip says it drags down to close. --%>
        <div class="home-sheet-grip" aria-hidden="true"></div>
        <header class="home-chooser-header">
          <button
            id="home-chooser-close"
            type="button"
            class="home-text-action home-icon-action"
            phx-click={close_chooser()}
            aria-label="Close"
            title="Close"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
          <h2>Choose a workout</h2>
        </header>
        <.library
          active_tab={@active_tab}
          filters_open?={@filters_open?}
          filters={@filters}
          current_level={@current_level}
          alternatives_empty?={@alternatives_empty?}
          alternatives_filtered_out?={@alternatives_filtered_out?}
          alternatives={@alternatives}
          current_plan_id={@current_plan_id}
        />
      </.focus_wrap>
    </div>
    <%!-- The backdrop mounts with each opening, however it was opened (a button or a swipe), and
         takes focus into the drawer. It follows the drawer, so its coming and going never moves
         the drawer in the page, which would cut the drawer's slide short. Escape listens only
         while the drawer is open. --%>
    <div
      :if={@chooser_open?}
      id="home-chooser-backdrop"
      phx-click={close_chooser()}
      phx-mounted={JS.focus(to: "#home-chooser-close")}
    >
    </div>
    """
  end

  attr(:active_tab, :atom, required: true)
  attr(:filters_open?, :boolean, required: true)
  attr(:filters, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:alternatives_empty?, :boolean, required: true)
  attr(:alternatives_filtered_out?, :boolean, required: true)
  attr(:alternatives, :any, required: true, doc: "the stream of workouts and videos to pick")
  attr(:current_plan_id, :any, default: nil, doc: "the plan Home shows, marked in the list")

  # The library: its tabs, filters and list.
  defp library(assigns) do
    ~H"""
    <div id="home-alternatives-toolbar">
      <div role="tablist" aria-label="Other workouts">
        <button
          :for={tab <- [:workouts, :videos]}
          id={"home-tab-#{tab}"}
          role="tab"
          type="button"
          phx-click="tab"
          phx-value-tab={tab}
          aria-selected={to_string(@active_tab == tab)}
        >
          {if tab == :workouts, do: "Workouts", else: "Videos"}
        </button>
      </div>
      <button
        id="home-filter-toggle"
        class="home-text-action home-icon-action"
        type="button"
        phx-click="toggle_filters"
        aria-expanded={to_string(@filters_open?)}
        aria-controls="home-filters"
        aria-label="Filter"
        title="Filter"
      >
        <.icon name="hero-adjustments-horizontal" class="size-5" />
      </button>
    </div>
    <%!-- The list opens on both types and the athlete's level and every one above. --%>
    <div :if={@filters_open?} id="home-filters">
      <div role="group" aria-label="Burpee type">
        <button
          :for={type <- [:six_count, :navy_seal]}
          id={"home-type-#{type}"}
          type="button"
          phx-click="filter"
          phx-value-kind="type"
          phx-value-filter={type}
          aria-pressed={to_string(MapSet.member?(@filters.types, type))}
        >
          {BurpeeTrainerWeb.Fmt.burpee_type(type)}
        </button>
      </div>
      <div class="home-filter-level-heading">
        <span>Levels</span>
        <button
          id="home-filter-reset"
          type="button"
          phx-click="reset_filters"
          class="home-text-action home-icon-action"
          aria-label="Reset filters"
          title="Reset filters"
        >
          <.icon name="hero-arrow-path" class="size-5" />
        </button>
      </div>
      <div role="group" aria-label="Level" aria-describedby="home-current-level">
        <button
          :for={level <- Enum.reverse(BurpeeTrainer.Levels.all_levels())}
          id={"home-level-#{level}"}
          type="button"
          phx-click="filter"
          phx-value-kind="level"
          phx-value-filter={level}
          aria-pressed={to_string(MapSet.member?(@filters.levels, level))}
        >
          {level |> BurpeeTrainerWeb.Fmt.level() |> String.replace_prefix("Level ", "")}
        </button>
      </div>
      <p id="home-current-level" class="sr-only">
        {BurpeeTrainerWeb.Fmt.level(@current_level)} is your level.
      </p>
    </div>
    <p
      :if={@alternatives_empty?}
      id="home-alternatives-empty"
      class="home-quiet"
    >
      <%= if @alternatives_filtered_out? do %>
        No {if(@active_tab == :videos, do: "videos", else: "workouts")} match these filters.
      <% else %>
        No {if(@active_tab == :videos, do: "videos", else: "workouts")} yet.
      <% end %>
    </p>
    <div id="home-alternatives" phx-update="stream">
      <.alternative
        :for={{id, item} <- @alternatives}
        id={id}
        item={item}
        current?={item.kind == :plan and item.source_id == @current_plan_id}
      />
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:item, :map, required: true)
  attr(:current?, :boolean, default: false)

  # A row says what each workout is: its name and minutes, then its sets in order and its reps.
  def alternative(assigns) do
    ~H"""
    <div id={@id} class="home-alternative-row">
      <button
        id={"#{@id}-select"}
        type="button"
        phx-click={hide_chooser() |> JS.push("select_alternative")}
        data-vt={@item.kind == :plan && "attach"}
        data-vt-from={@item.kind == :plan && ".home-alternative-name"}
        phx-value-id={@item.source_id}
        phx-value-kind={@item.kind}
        aria-current={@current? && "true"}
        class="home-alternative"
      >
        <span class="home-alternative-line">
          <span class="home-alternative-name">{@item.name}</span>
          <span>{duration_label(@item.duration_sec)}</span>
        </span>
        <span class="home-alternative-line home-quiet">
          <span class="home-alternative-sets">{@item.sets}</span>
          <span>{reps_label(@item.reps, @item.burpee_type)}</span>
        </span>
      </button>
    </div>
    """
  end

  @doc "The sets of a workout as lines; a video has none."
  def lines(%WorkoutPlan{} = plan), do: Shape.lines(plan.definition_json)
  def lines(_video), do: []

  @doc "A workout's total: `20 min, 135 six-count`."
  def totals(%WorkoutPlan{} = plan),
    do: totals(plan.target_duration_sec, plan.target_reps, plan.burpee_type)

  def totals(video), do: totals(video.duration_sec, video.burpee_count, video.burpee_type)

  def totals(seconds, nil, _type), do: duration_label(seconds)
  def totals(nil, reps, type), do: reps_label(reps, type)
  def totals(seconds, reps, type), do: "#{duration_label(seconds)}, #{reps_label(reps, type)}"

  defp reps_label(nil, type), do: Fmt.burpee_type(type)
  defp reps_label(reps, type), do: "#{reps} #{Fmt.burpee_type_mid(type)}"

  defp agent({:coach, agent}), do: agent

  defp catch_up_label(%{workouts: workouts, days: 1}), do: "#{workouts} workouts left, 1 day."

  defp catch_up_label(%{workouts: workouts, days: days}),
    do: "#{workouts} workouts left, #{days} days."

  defp reschedule_prompt(%{workouts: workouts, days: days}) do
    left = if days == 1, do: "today is the last day", else: "#{days} days are left"

    "I have #{workouts} burpee workouts still queued this week in the burpee trainer " <>
      "and #{left}. Reschedule what is left."
  end

  @doc "A queued day as Home says it: Today, Tomorrow, the weekday and date, or the day it was left from."
  def day_name(date, today) do
    case Date.diff(date, today) do
      0 -> "Today"
      1 -> "Tomorrow"
      diff when diff < 0 -> Calendar.strftime(date, "From %A")
      _ -> Calendar.strftime(date, "%a %-d %b")
    end
  end

  @doc "When the next workout is, in the middle of a sentence: `tomorrow`, `on Wednesday`, `on 4 Jan`."
  def day_in_sentence(date, today) do
    case Date.diff(date, today) do
      1 -> "tomorrow"
      diff when diff in 2..6 -> Calendar.strftime(date, "on %A")
      _ -> Calendar.strftime(date, "on %-d %b")
    end
  end

  @doc "A planned length as Home says it: `20 min`, or `2 min 30 s`."
  def duration_label(nil), do: "Duration unknown"
  def duration_label(seconds) when rem(seconds, 60) == 0, do: "#{div(seconds, 60)} min"
  def duration_label(seconds), do: "#{div(seconds, 60)} min #{rem(seconds, 60)} s"
end
