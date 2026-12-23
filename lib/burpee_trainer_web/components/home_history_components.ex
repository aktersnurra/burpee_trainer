defmodule BurpeeTrainerWeb.HomeHistoryComponents do
  @moduledoc "Progress: level and streak, the coach's look back, each type's best against its goal, the reps chart, the session a point opens and the days trained."

  use BurpeeTrainerWeb, :html

  alias BurpeeTrainerWeb.{Fmt, HomeCoachComponents}
  alias Phoenix.LiveView.JS

  # Where the chart's top (each type's goal) and bottom lines sit, in percent of its height.
  @plot_top 4
  @plot_bottom 96

  # How many recent weeks the day grid holds: those that fit the column.
  @grid_weeks 18

  def grid_weeks, do: @grid_weeks

  attr(:current_scope, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:progress_summary, :any, required: true)
  attr(:coach_goals, :any, required: true)
  attr(:coach_status, :any, required: true)
  attr(:history_streak, :integer, required: true)
  attr(:history_error, :any, required: true)
  attr(:history_available?, :boolean, required: true)
  attr(:history_empty?, :boolean, required: true)
  attr(:history_grid_weeks, :list, required: true)

  attr(:flame_arrival, :any,
    default: nil,
    doc: "the week a save just brought to its target; its flame pops in"
  )

  attr(:history_weeks, :list, required: true)
  attr(:history_points, :map, required: true)
  attr(:history_shown, :list, required: true, doc: "the types whose lines show")
  attr(:history_snapshot_now, :any, required: true)
  attr(:history_gauges, :list, required: true)
  attr(:history_selected_session, :any, required: true)
  attr(:history_confirm_delete?, :boolean, required: true)

  def panel(assigns) do
    ~H"""
    <section id="home-history" aria-labelledby="home-history-heading" class="history">
      <div class="history-title">
        <%!-- Progress is titled by where you stand: your level. --%>
        <h1
          id="home-history-heading"
          tabindex="-1"
          phx-mounted={JS.focus(to: "#home-history-heading")}
          class="home-title"
          aria-label={"Progress, #{Fmt.level(@current_level)}"}
        >
          {Fmt.level(@current_level)}
        </h1>
        <%!-- Weeks in a row at 80 minutes; nothing while there is no run. --%>
        <span
          :if={@history_streak > 0}
          id="history-streak"
          class="history-streak"
          role="img"
          title={streak_label(@history_streak)}
          aria-label={streak_label(@history_streak)}
        >
          <span aria-hidden="true">{@history_streak}</span>
          <.icon name="hero-fire" class="size-5" />
        </span>
      </div>
      <HomeCoachComponents.look_back summary={@progress_summary} />
      <HomeCoachComponents.goals coach_goals={@coach_goals} coach_status={@coach_status} />
      <div id="progress-gauges" class="progress-gauges">
        <.gauge :for={gauge <- @history_gauges} gauge={gauge} />
      </div>
      <p :if={@history_error} id="home-history-error" role="status">{@history_error}</p>
      <%= if is_nil(@history_error) and @history_available? do %>
        <section id="home-history-reps" aria-labelledby="home-history-reps-heading">
          <h2 id="home-history-reps-heading">Reps per 20 minutes</h2>
          <.trend_chart
            points={@history_points}
            shown={@history_shown}
            empty?={@history_empty?}
            period_start={List.first(@history_weeks).start}
            now={@history_snapshot_now}
            gauges={@history_gauges}
          />
          <%!-- The session a point opened: when, its reps and time, and the bin. --%>
          <.session_row
            :if={@history_selected_session}
            session={@history_selected_session}
            timezone={@current_scope.user.timezone}
            confirm?={@history_confirm_delete?}
          />
        </section>
        <.week_grid weeks={@history_grid_weeks} flame_arrival={@flame_arrival} />
      <% end %>
      <p
        :if={not @history_available? and is_nil(@history_error)}
        id="home-history-empty"
        class="history-coach-summary"
      >
        No workouts yet. Complete a workout to begin tracking your training.
      </p>
    </section>
    """
  end

  defp streak_label(1), do: "1 week in a row at the weekly target"
  defp streak_label(weeks), do: "#{weeks} weeks in a row at the weekly target"

  defp open_session, do: JS.push("history_session")

  attr(:weeks, :list, required: true)
  attr(:flame_arrival, :any, default: nil)

  # The days you trained, as GitHub draws contributions: a column a week from Monday, Monday on
  # top, each day in its type's colour (split diagonally for both).
  defp week_grid(assigns) do
    ~H"""
    <section :if={@weeks != []} id="home-history-weekly" aria-labelledby="home-history-weekly-heading">
      <div class="history-heading">
        <h2 id="home-history-weekly-heading">Days you trained</h2>
        <span>{grid_minutes(@weeks)} min in {length(@weeks)} weeks</span>
      </div>
      <div id="home-history-week-grid" class="home-history-days">
        <span
          :for={label <- ["", "M", "", "W", "", "F", "", "", ""]}
          class="home-history-dayname"
          aria-hidden="true"
        >{label}</span>
        <%= for week <- @weeks do %>
          <span class="home-history-month" aria-hidden="true">{month_label(week)}</span>
          <span
            :for={day <- week.days}
            id={"home-history-day-#{Date.to_iso8601(day.date)}"}
            class={["home-history-day", day_kind(day)]}
            data-minutes={day.minutes}
            role={!day.future? && "img"}
            aria-label={!day.future? && day_title(day)}
            aria-hidden={day.future? && "true"}
            title={!day.future? && day_title(day)}
          ></span>
          <%!-- Under a week at target, a flame: the current streak's deepen week by week in the
               streak's amber, those of an earlier streak are grey. The week a save just brought
               to its target pops its flame in. --%>
          <span
            id={week.target? && "home-history-flame-#{Date.to_iso8601(week.start)}"}
            class={[
              "home-history-flame",
              week.target? && week.start == @flame_arrival && "home-history-flame-new"
            ]}
            data-step={week.streak_week && min(week.streak_week, 4)}
            role={week.target? && "img"}
            aria-label={week.target? && flame_label(week)}
            aria-hidden={!week.target? && "true"}
          ><.icon :if={week.target?} name="hero-fire" class="home-history-flame-icon" /></span>
        <% end %>
      </div>
      <p class="home-history-days-key" aria-hidden="true">
        <span><i class="home-history-day-six"></i>Six-count</span>
        <span><i class="home-history-day-seal"></i>Navy SEAL</span>
        <span><i class="home-history-day-both"></i>Both</span>
      </p>
    </section>
    """
  end

  defp flame_label(week) do
    "Week of #{Calendar.strftime(week.start, "%-d %b")} at target" <>
      if(week.streak_week, do: ", in your streak", else: "")
  end

  defp grid_minutes(weeks), do: weeks |> Enum.sum_by(& &1.seconds) |> div(60)

  # A month's name over the week whose Monday is its first.
  defp month_label(week), do: if(week.start.day <= 7, do: Calendar.strftime(week.start, "%b"))

  defp day_kind(%{future?: true}), do: "home-history-day-future"
  defp day_kind(%{types: [:six_count, :navy_seal]}), do: "home-history-day-both"
  defp day_kind(%{types: [:six_count]}), do: "home-history-day-six"
  defp day_kind(%{types: [:navy_seal]}), do: "home-history-day-seal"
  defp day_kind(_day), do: nil

  defp day_title(day) do
    trained =
      case day.types do
        [] -> ""
        types -> Enum.map_join(types, " and ", &type_sentence/1) <> ", "
      end

    "#{Calendar.strftime(day.date, "%a %-d %b")}: #{trained}#{day_duration(day.seconds)}"
  end

  defp day_duration(0), do: "rest"
  defp day_duration(seconds) when seconds < 60, do: "#{seconds} sec"
  defp day_duration(seconds) when rem(seconds, 60) == 0, do: "#{div(seconds, 60)} min"
  defp day_duration(seconds), do: "#{div(seconds, 60)} min #{rem(seconds, 60)} sec"

  attr(:gauge, :map, required: true)

  # One burpee type: a rule that fills towards its goal, its name, its best in 20 minutes and
  # what that is measured against: the goal, or with none the reps of the next level.
  defp gauge(assigns) do
    assigns = assign(assigns, number: gauge_number(assigns.gauge), aim: aim(assigns.gauge))

    ~H"""
    <section
      id={"progress-gauge-#{@gauge.burpee_type}"}
      class={["progress-gauge", "progress-key-#{series_class(@gauge.burpee_type)}"]}
      data-kind={@gauge.kind}
      aria-label={"#{type_sentence(@gauge.burpee_type)}, best in 20 minutes"}
    >
      <div class="progress-gauge-rule" aria-hidden="true">
        <span style={"width: #{filled(@number, @aim)}%"}></span>
      </div>
      <p>{type_sentence(@gauge.burpee_type)}</p>
      <p class="progress-gauge-number">{@number || "–"}</p>
      <p :if={gauge_label(@gauge)} class="progress-gauge-label">{gauge_label(@gauge)}</p>
    </section>
    """
  end

  defp gauge_number(%{kind: :none}), do: nil
  defp gauge_number(%{kind: :first, reps: reps}), do: reps
  defp gauge_number(%{best: best}), do: best

  defp aim(%{goal: goal}), do: goal.burpee_count_target
  defp aim(%{next_level: {_level, reps}}), do: reps
  defp aim(_gauge), do: nil

  defp filled(number, aim) when is_integer(number) and is_integer(aim),
    do: min(round(number / aim * 100), 100)

  defp filled(_number, _aim), do: 0

  defp gauge_label(%{kind: :goal} = gauge), do: "of #{aim(gauge)} #{Fmt.goal_by(gauge.goal)}"

  defp gauge_label(%{kind: :reached, reached_on: on}),
    do: "Reached #{Calendar.strftime(on, "%-d %b")}"

  defp gauge_label(%{kind: :first}), do: "First session"
  defp gauge_label(%{kind: :none}), do: "No sessions yet"
  defp gauge_label(gauge), do: if(aim = aim(gauge), do: "of #{aim}")

  defp type_sentence(:six_count), do: "Six-count"
  defp type_sentence(:navy_seal), do: "Navy SEAL"

  attr(:points, :map, required: true)
  attr(:shown, :list, required: true)
  attr(:empty?, :boolean, required: true)
  attr(:period_start, :any, default: nil)
  attr(:now, :any, default: nil)
  attr(:gauges, :list, default: [])

  # One chart for both types on one time axis, each on its own scale: six-count reads off the
  # left axis as a solid navy line, Navy SEAL off the right as a dashed sky one, each axis in
  # its line's colour. Each scale tops out at the type's goal when it has one.
  def trend_chart(assigns) do
    series = [
      %{
        type: :six_count,
        dom_id: "home-history-six-count",
        label: "Six-count",
        points: assigns.points.six_count
      },
      %{
        type: :navy_seal,
        dom_id: "home-history-navy-seal",
        label: "Navy SEAL",
        points: assigns.points.navy_seal
      }
    ]

    scales = scales(series, assigns.gauges)
    bounds = time_bounds(series, assigns.period_start, assigns.now)

    plots =
      series
      |> plot_series(scales, bounds)
      |> Enum.filter(&(&1.points != []))
      |> Enum.map(fn series ->
        {lo, hi} = scales[series.type]
        Map.merge(series, %{lo: lo, hi: hi})
      end)

    # A line that is alone always shows, whatever was hidden while there were two.
    plots =
      Enum.map(plots, &Map.put(&1, :hidden?, length(plots) == 2 and &1.type not in assigns.shown))

    assigns =
      assign(assigns,
        plots: plots,
        months: month_ticks(bounds),
        plot_top: @plot_top,
        plot_bottom: @plot_bottom
      )

    ~H"""
    <figure
      id="home-history-trend"
      phx-hook="ChartDraw"
      phx-remove={removed_target_focus("home-history-trend")}
      class="home-history-trend"
      aria-labelledby="home-history-reps-heading"
    >
      <%= if @empty? or @plots == [] do %>
        <p class="home-quiet">No measured sessions in this period.</p>
      <% else %>
        <%!-- With both types, each name hides or shows its line; one type alone is only named. --%>
        <div class="home-history-legend" role="group" aria-label="Lines shown">
          <button
            :for={plot <- @plots}
            id={"home-history-show-#{series_class(plot.type)}"}
            type="button"
            phx-click="history_toggle_type"
            phx-value-type={plot.type}
            disabled={length(@plots) == 1}
            aria-pressed={to_string(plot.type in @shown or length(@plots) == 1)}
            class={["home-history-legend-item", "progress-key-#{series_class(plot.type)}"]}
          >
            {plot.label}
          </button>
        </div>
        <div class="home-history-chart">
          <div
            :for={plot <- @plots}
            id={"home-history-trend-axis-#{series_class(plot.type)}"}
            class={[
              "home-history-trend-axis",
              "progress-key-#{series_class(plot.type)}",
              plot.type == :six_count && "home-history-axis-left",
              plot.type == :navy_seal && "home-history-axis-right"
            ]}
            data-hidden={plot.hidden?}
            aria-hidden="true"
          >
            <span style={"top: #{@plot_top}%"}>{plot.hi}</span>
            <span style="top: 50%">{div(plot.hi + plot.lo, 2)}</span>
            <span style={"top: #{@plot_bottom}%"}>{plot.lo}</span>
          </div>
          <div class="home-history-plot-area">
            <svg
              viewBox="0 0 100 100"
              preserveAspectRatio="none"
              aria-hidden="true"
              class="home-history-svg"
            >
              <line
                :for={y <- [@plot_top, 50, @plot_bottom]}
                x1="0"
                x2="100"
                y1={y}
                y2={y}
                class="home-history-grid"
              />
              <polyline
                :for={plot <- @plots}
                class={["home-history-line", "progress-key-#{series_class(plot.type)}"]}
                data-hidden={plot.hidden?}
                stroke-dasharray={plot.type == :navy_seal && "4 3"}
                points={plot.line}
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                vector-effect="non-scaling-stroke"
              />
            </svg>
            <div :for={plot <- @plots} data-hidden={plot.hidden?} inert={plot.hidden?}>
              <button
                :for={point <- plot.points}
                id={"home-history-point-#{point.id}"}
                phx-remove={removed_target_focus("home-history-point-#{point.id}")}
                type="button"
                phx-click={open_session()}
                phx-value-id={point.id}
                phx-value-source="point"
                aria-label={"#{plot.label}, #{DateTime.to_iso8601(point.completed_at)}, #{point.actual_reps} actual reps, #{point.actual_duration_sec} seconds actual duration, density #{point.density} reps per 20 min"}
                style={"left: #{point.x}%; top: #{point.y}%;"}
                class={["home-history-point", "home-history-point-#{series_class(plot.type)}"]}
              >
                <span aria-hidden="true"></span>
              </button>
            </div>
          </div>
          <div class="home-history-months" aria-hidden="true">
            <span :for={{x, label} <- @months} style={"left: #{x}%"}>{label}</span>
          </div>
        </div>
      <% end %>
    </figure>
    """
  end

  attr(:session, BurpeeTrainer.Workouts.WorkoutSession, required: true)
  attr(:timezone, :string, required: true)
  attr(:confirm?, :boolean, required: true)

  # The opened session: its name, reps and time, then when and its tags, and its trash. The
  # first tap on the trash arms it, the second deletes.
  defp session_row(assigns) do
    ~H"""
    <div
      id="home-history-opened"
      phx-remove={removed_target_focus("home-history-opened")}
      class="history-session"
    >
      <div id={"home-history-session-#{@session.id}"} class="history-session-text">
        <p class="home-alternative-line">
          <span class="home-alternative-name">{display_name(@session)}</span>
          <span>{Fmt.duration_sec(@session.duration_sec_actual)}</span>
        </p>
        <p class="home-alternative-line home-quiet">
          <span>
            {Enum.join([local_completion(@session, @timezone) | tags(@session)], ", ")}
          </span>
          <span>{@session.burpee_count_actual || "—"} {Fmt.burpee_type_mid(@session.burpee_type)}</span>
        </p>
      </div>
      <button
        id={"home-history-delete-#{@session.id}"}
        type="button"
        class={["home-text-action home-icon-action", @confirm? && "history-delete-armed"]}
        phx-click={if(@confirm?, do: "history_delete_session", else: "history_confirm_delete")}
        aria-label={if(@confirm?, do: "Confirm delete session", else: "Delete session")}
        title={if(@confirm?, do: "Tap again to delete", else: "Delete")}
      >
        <.icon name="hero-trash" class="size-5" />
      </button>
    </div>
    """
  end

  defp tags(%{tags: tags}) when is_binary(tags),
    do:
      tags
      |> String.split(",", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&(&1 |> String.replace("_", " ") |> String.capitalize()))

  defp tags(_session), do: []

  # The time axis: from the period's start (or the first point) to now (or the last point).
  defp time_bounds(series, period_start, now) do
    timestamps =
      series
      |> Enum.flat_map(& &1.points)
      |> Enum.map(&DateTime.to_unix(&1.completed_at, :microsecond))

    first =
      case period_start do
        %Date{} = date ->
          DateTime.new!(date, ~T[00:00:00], "Etc/UTC") |> DateTime.to_unix(:microsecond)

        nil ->
          Enum.min(timestamps, fn -> 0 end)
      end

    last =
      case now do
        %DateTime{} = at -> DateTime.to_unix(at, :microsecond)
        nil -> Enum.max(timestamps, fn -> 0 end)
      end

    {first, last}
  end

  # A month's name under the time axis where the month starts. Over a year, only each
  # January shows, as its year.
  defp month_ticks({first, last}) when last <= first, do: []

  defp month_ticks({first, last}) do
    from = first |> DateTime.from_unix!(:microsecond) |> DateTime.to_date()
    to = last |> DateTime.from_unix!(:microsecond) |> DateTime.to_date()
    long? = Date.diff(to, from) > 366

    from
    |> Date.beginning_of_month()
    |> Stream.iterate(&(&1 |> Date.end_of_month() |> Date.add(1)))
    |> Stream.drop_while(&(Date.compare(&1, from) == :lt))
    |> Enum.take_while(&(Date.compare(&1, to) != :gt))
    |> Enum.filter(&(not long? or &1.month == 1))
    |> Enum.map(fn month ->
      at = DateTime.new!(month, ~T[00:00:00], "Etc/UTC") |> DateTime.to_unix(:microsecond)
      label = if long?, do: Integer.to_string(month.year), else: Calendar.strftime(month, "%b")
      {Float.round((at - first) / (last - first) * 100, 2), label}
    end)
  end

  defp plot_series(series, scales, {first, last}) do
    Enum.map(series, fn series ->
      {lo, hi} = Map.get(scales, series.type, {0, 1})

      points =
        Enum.sort_by(series.points, &{DateTime.to_unix(&1.completed_at, :microsecond), &1.id})

      plotted =
        Enum.map(points, fn point ->
          timestamp = DateTime.to_unix(point.completed_at, :microsecond)

          x =
            if first == last,
              do: 50.0,
              else: max(4.0, min(96.0, (timestamp - first) / (last - first) * 100))

          Map.merge(point, %{
            x: x,
            y:
              max(
                2.0,
                @plot_bottom - (point.density - lo) / (hi - lo) * (@plot_bottom - @plot_top)
              )
          })
        end)

      Map.merge(series, %{points: plotted, line: Enum.map_join(plotted, " ", &"#{&1.x},#{&1.y}")})
    end)
  end

  # Each type's range: up to its goal when it has one, else its best rounded up; down to a
  # little under its lowest point.
  defp scales(series, gauges) do
    for %{points: [_ | _] = points, type: type} <- series, into: %{} do
      densities = Enum.map(points, & &1.density)

      hi =
        case Enum.find(gauges, &(&1.burpee_type == type)) do
          %{kind: :goal, goal: goal} -> goal.burpee_count_target
          _ -> max(ceil(Enum.max(densities) / 20) * 20, 20)
        end

      lo = (Enum.min(densities) * 0.8 / 10) |> floor() |> Kernel.*(10) |> max(0) |> min(hi - 10)
      {type, {lo, hi}}
    end
  end

  defp series_class(type), do: type |> Atom.to_string() |> String.replace("_", "-")

  defp removed_target_focus(id),
    do:
      JS.focus(
        to:
          "#home-history:not([hidden]):not([inert]):has(##{id}:focus-within) #home-history-heading"
      )

  defp display_name(%{display_name_snapshot: name}) when is_binary(name) and name != "", do: name

  defp display_name(%{burpee_type: type}) when type in [:six_count, :navy_seal],
    do: type_sentence(type)

  defp display_name(%{source_kind: :video}), do: "Video workout"
  defp display_name(_), do: "Workout"

  defp local_completion(%{completed_at: %DateTime{} = completed_at}, timezone) do
    case DateTime.shift_zone(completed_at, timezone) do
      {:ok, local_datetime} -> local_completion_label(local_datetime)
      {:error, _reason} -> "Completion date and time unavailable"
    end
  end

  defp local_completion(_session, _timezone), do: "Completion date and time unavailable"

  # "Sun 11 Oct, 10:00", with the year only when it is not this one.
  defp local_completion_label(%DateTime{} = local) do
    year = if local.year == Date.utc_today().year, do: "", else: " %Y"
    Calendar.strftime(local, "%a %-d %b#{year}, %H:%M")
  end
end
