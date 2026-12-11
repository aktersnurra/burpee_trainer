defmodule BurpeeTrainerWeb.HomeWorkoutComponents do
  use BurpeeTrainerWeb, :html
  alias BurpeeTrainer.Coach.Provider

  defp open_chooser do
    JS.set_attribute({"inert", ""},
      to: "#home-summary, .home-workout-actions, #home-expansion-content, .home-choose-head"
    )
    |> JS.remove_attribute("hidden", to: "#home-alternatives-panel")
    |> JS.focus(to: "#home-chooser-close")
    |> JS.push("open_chooser")
  end

  defp close_chooser do
    JS.set_attribute({"hidden", ""}, to: "#home-alternatives-panel")
    |> JS.remove_attribute("inert",
      to: "#home-summary, .home-workout-actions, #home-expansion-content, .home-choose-head"
    )
    |> JS.focus(to: "#home-summary, #home-library")
    |> JS.push("close_chooser")
  end

  @start_choices %{
    "camera" => {"Camera tracking", "hero-video-camera", "hero-video-camera-solid"},
    "warmup" => {"Warmup", "hero-fire", "hero-fire-solid"}
  }

  attr(:choice, :string, required: true, values: Map.keys(@start_choices))
  attr(:pressed, :boolean, required: true)

  # A start toggle beside play or Resume, as the device remembers it (`StartChoices`). The
  # server renders it and leaves it to its hook.
  def start_choice(assigns) do
    {label, icon, solid} = Map.fetch!(@start_choices, assigns.choice)
    assigns = assign(assigns, label: label, icon: icon, solid: solid)

    ~H"""
    <button
      id={"home-start-#{@choice}"}
      type="button"
      phx-hook="HomeStartChoice"
      phx-update="ignore"
      data-start-choice={@choice}
      aria-pressed={to_string(@pressed)}
      aria-label={@label}
      title={@label}
      class="home-text-action home-start-choice"
    >
      <%!-- The state in the icon: the hook flips aria-pressed, the styles show the matching
           one, solid when on, an outline struck through when off. --%>
      <span class="home-start-icon" data-when="on"><.icon name={@solid} class="size-6" /></span>
      <span class="home-start-icon" data-when="off"><.icon name={@icon} class="size-6" /></span>
    </button>
    """
  end

  attr(:expanded?, :boolean, required: true)
  attr(:start_choices, :map, required: true)
  attr(:start_client_session_id, :string, required: true)
  attr(:inspection_rows, :list, required: true)
  attr(:expanded_groups, :any, required: true)
  attr(:coaches, :list, required: true)
  attr(:local_error, :any, required: true)
  attr(:chooser_open?, :boolean, required: true)
  attr(:flash, :map, required: true)
  attr(:active_tab, :atom, required: true)
  attr(:filters_open?, :boolean, required: true)
  attr(:filters, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:alternatives_empty?, :boolean, required: true)
  attr(:alternatives_filtered_out?, :boolean, required: true)
  attr(:alternatives, :any, required: true, doc: "the stream of workouts and videos to pick")
  attr(:home_next, :any, required: true, doc: "the `Home.Next` shown")
  attr(:catch_up, :any, required: true, doc: "`Home.State.catch_up/1`")
  attr(:today, Date, required: true)

  # The next workout in the queue. Swipe right to pick another (the drawer's button does the same).
  def workspace(assigns) do
    assigns = assign(assigns, shape: shape(assigns.home_next.workout))

    ~H"""
    <section id="home-ready-recommendation" data-expanded={to_string(@expanded?)}>
      <div id="home-workout-area">
        <div id="home-workout-hero" class="home-queued">
          <%!-- More workouts than weekend days: a way to Claude, and play still starts this one. --%>
          <p :if={@catch_up} id="home-catch-up" class="home-catch-up">
            {catch_up_label(@catch_up)}
            <.coach_link
              id="home-reschedule"
              coaches={@coaches}
              prompt={reschedule_prompt(@catch_up)}
              label="Reschedule"
              says="Reschedule with {coach}: opens {coach} with the week named"
              menu?={false}
            />
          </p>
          <%!-- The day is always named, so tomorrow's workout cannot pass for today's. --%>
          <p id="home-next-day" class="home-next-day">
            {day_name(@home_next.item.scheduled_on, @today)}
          </p>
          <h1 id="home-workout-name" class="home-workout-name">{@home_next.workout.name}</h1>
          <p class="home-workout-totals">{totals(@home_next.workout)}</p>
          <%!-- The sets open under the line that sums them up; nothing else moves. --%>
          <button
            id="home-summary"
            type="button"
            phx-click="toggle_summary"
            class="home-sets-toggle"
            aria-expanded={to_string(@expanded?)}
            aria-controls="home-expansion-content"
          >
            <span :if={@shape} id="home-shape">{@shape}</span>
            <span :if={!@shape}>Details</span>
            <.icon name="hero-chevron-down" class="size-4 home-sets-chevron" />
          </button>
          <div id="home-expansion" class="home-expansion" data-open={to_string(@expanded?)}>
            <section
              id="home-expansion-content"
              class="home-expansion-content"
              inert={!@expanded?}
              aria-hidden={to_string(!@expanded?)}
            >
              <.inspection rows={@inspection_rows} expanded={@expanded_groups} />
            </section>
          </div>
          <p id="home-adjustment-error" role="status" class="home-local-message">
            {@local_error}
          </p>
          <%!-- Who queued it and why; a workout picked by hand has neither. --%>
          <p
            :if={@home_next.item.reason}
            id="home-queue-reason"
            class="home-coach-summary-text"
          >
            {@home_next.item.reason}
            <span id="home-queue-agent" class="home-queue-agent">
              {agent(@home_next.item.source)}
            </span>
          </p>
          <%!-- Swap or change: the library, or the coach in a new chat with the workout named. --%>
          <div class="home-secondary-actions">
            <button
              id="home-swap"
              type="button"
              class="home-text-action home-word-action"
              phx-click={open_chooser()}
              aria-label="Swap: choose another workout"
              aria-haspopup="dialog"
              aria-controls="home-alternatives-panel"
            >
              <.icon name="hero-arrows-right-left" class="size-5" /> Swap
            </button>
            <.coach_link
              id="home-edit"
              coaches={@coaches}
              prompt={edit_prompt(@home_next, @today)}
              label="Change"
              says="Change with {coach}: opens {coach} with this workout named"
            />
          </div>
        </div>
        <%!-- Start is docked at the bottom of a phone or tablet, under the thumb; on a wide
             screen it sits under the workout. --%>
        <div class="home-workout-actions home-dock">
          <.start_choice choice="camera" pressed={@start_choices["camera"]} />
          <button
            id="home-action"
            data-primary-action="start"
            type="button"
            phx-click="start_workout"
            phx-value-client_session_id={@start_client_session_id}
            aria-label="Start workout"
            title="Start workout"
            class="home-primary-action home-play-action"
          >
            <.icon name="hero-play-solid" class="size-6" />
          </button>
          <.start_choice choice="warmup" pressed={@start_choices["warmup"]} />
        </div>
        <.chooser
          chooser_open?={@chooser_open?}
          flash={@flash}
          active_tab={@active_tab}
          filters_open?={@filters_open?}
          filters={@filters}
          current_level={@current_level}
          alternatives_empty?={@alternatives_empty?}
          alternatives_filtered_out?={@alternatives_filtered_out?}
          alternatives={@alternatives}
          current_plan_id={current_plan_id(@home_next.workout)}
        />
      </div>
    </section>
    """
  end

  # The drawer, one tap, under the workout's sets once it is opened: the collapsed Home is
  # the workout and Play alone.
  attr(:chooser_open?, :boolean, required: true)
  attr(:flash, :map, required: true)
  attr(:active_tab, :atom, required: true)
  attr(:filters_open?, :boolean, required: true)
  attr(:filters, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:alternatives_empty?, :boolean, required: true)
  attr(:alternatives_filtered_out?, :boolean, required: true)
  attr(:alternatives, :any, required: true, doc: "the stream of workouts and videos to pick")
  attr(:current_plan_id, :any, default: nil, doc: "the plan Home shows, marked in the list")

  def chooser(assigns) do
    ~H"""
    <div
      id="home-alternatives-panel"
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
          flash={@flash}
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

  attr(:flash, :map, required: true)
  attr(:active_tab, :atom, required: true)
  attr(:filters_open?, :boolean, required: true)
  attr(:filters, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:alternatives_empty?, :boolean, required: true)
  attr(:alternatives_filtered_out?, :boolean, required: true)
  attr(:alternatives, :any, required: true, doc: "the stream of workouts and videos to pick")
  attr(:current_plan_id, :any, default: nil, doc: "the plan Home shows, marked in the list")

  # The library: its tabs, filters and list. The drawer holds it, and so does Home itself when
  # nothing is planned.
  defp library(assigns) do
    ~H"""
    <p
      :if={Phoenix.Flash.get(@flash, :error)}
      id="home-chooser-error"
      role="alert"
      tabindex="-1"
      class="home-local-message focus-visible:outline-2 focus-visible:outline-offset-2"
    >
      {Phoenix.Flash.get(@flash, :error)}
    </p>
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
      class="home-local-message"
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
  attr(:coaches, :list, required: true, doc: "the account's coaches, the default first")
  attr(:prompt, :string, required: true, doc: "what the new chat opens with")
  attr(:label, :string, required: true, doc: "the visible words; {coach} is the coach's name")
  attr(:says, :string, required: true, doc: "the accessible name; {coach} is the coach's name")
  attr(:class, :string, default: "home-text-action home-word-action")
  attr(:menu?, :boolean, default: true, doc: "offer the choice of coach beside this link")
  slot(:inner_block)

  @doc """
  A link that opens the default coach on a new chat with the prompt typed. With more than one
  coach connected an arrow beside it opens the menu that changes the default.
  """
  def coach_link(%{coaches: [default | _]} = assigns) do
    name = Provider.name(default)

    assigns =
      assign(assigns,
        default: default,
        label: String.replace(assigns.label, "{coach}", name),
        says: String.replace(assigns.says, "{coach}", name),
        choice?: assigns.menu? and match?([_, _ | _], assigns.coaches)
      )

    ~H"""
    <span class="home-coach" phx-click-away={@choice? && close_coach_menu(@id)}>
      <a
        id={@id}
        href={Provider.chat_url(@default, @prompt)}
        target="_blank"
        rel="noopener"
        class={@class}
        aria-label={@says}
      >
        <.coach_icon provider={@default} /> {@label}{render_slot(@inner_block)}
      </a>
      <button
        :if={@choice?}
        id={"#{@id}-coaches"}
        type="button"
        class="home-coach-more"
        aria-label="Change coach"
        aria-haspopup="menu"
        aria-expanded="false"
        aria-controls={"#{@id}-menu"}
        phx-click={
          JS.toggle_attribute({"hidden", ""}, to: "##{@id}-menu")
          |> JS.toggle_attribute({"aria-expanded", "true", "false"})
        }
      >
        <.icon name="hero-chevron-right-mini" class="size-4" />
      </button>
      <div
        :if={@choice?}
        id={"#{@id}-menu"}
        class="home-coach-menu"
        role="menu"
        aria-label="Coach"
        hidden
        phx-window-keydown={close_coach_menu(@id)}
        phx-key="escape"
      >
        <button
          :for={coach <- @coaches}
          type="button"
          role="menuitemradio"
          aria-checked={to_string(coach == @default)}
          phx-click={close_coach_menu(@id) |> JS.push("set_coach")}
          phx-value-coach={coach}
        >
          <.coach_icon provider={coach} />
          <span>{Provider.name(coach)}</span>
          <.icon :if={coach == @default} name="hero-check-mini" class="size-4" />
        </button>
      </div>
    </span>
    """
  end

  defp close_coach_menu(id) do
    JS.set_attribute({"hidden", ""}, to: "##{id}-menu")
    |> JS.set_attribute({"aria-expanded", "false"}, to: "##{id}-coaches")
  end

  attr(:provider, :atom, required: true)

  # Claude's mark ships with the app; another coach's is the one stored when it connected
  # (`CoachIconController` serves it, or a plain mark until there is one).
  defp coach_icon(%{provider: :claude} = assigns) do
    ~H"""
    <img
      src={~p"/images/agents/claude.png"}
      alt=""
      width="20"
      height="20"
      class="home-agent-icon home-agent-icon-small"
    />
    """
  end

  defp coach_icon(assigns) do
    ~H"""
    <img
      src={~p"/coach-icons/#{@provider}"}
      alt=""
      width="20"
      height="20"
      class="home-agent-icon home-agent-icon-small"
    />
    """
  end

  attr(:coaches, :list, required: true)
  attr(:local_error, :any, required: true)
  attr(:chooser_open?, :boolean, required: true)
  attr(:flash, :map, required: true)
  attr(:active_tab, :atom, required: true)
  attr(:filters_open?, :boolean, required: true)
  attr(:filters, :map, required: true)
  attr(:current_level, :atom, required: true)
  attr(:alternatives_empty?, :boolean, required: true)
  attr(:alternatives_filtered_out?, :boolean, required: true)
  attr(:alternatives, :any, required: true, doc: "the stream of workouts and videos to pick")

  # Nothing is planned: the same head as a planned day, with the library and the coach as its
  # two actions, where Swap and Change are. The library opens in the drawer.
  def choose(assigns) do
    ~H"""
    <section id="home-ready-recommendation" class="home-choose" data-expanded="true">
      <header class="home-choose-head">
        <p class="home-next-day">Today</p>
        <h1 class="home-state-heading">Nothing planned</h1>
        <div class="home-secondary-actions">
          <button
            id="home-library"
            data-primary-action="choose"
            type="button"
            class="home-text-action home-word-action"
            phx-click={open_chooser()}
            aria-label="Library: choose a workout"
            aria-haspopup="dialog"
            aria-controls="home-alternatives-panel"
          >
            <.icon name="hero-queue-list" class="size-5" /> Library
          </button>
          <.coach_link
            id="home-ask-plan"
            coaches={@coaches}
            prompt="Plan my burpee workout for today in the burpee trainer."
            label="Plan"
            says="Plan with {coach}: opens {coach} to plan today's workout"
          />
        </div>
      </header>
      <p :if={@local_error} id="home-initialization-error" role="status">
        {@local_error}
      </p>
      <.chooser
        chooser_open?={@chooser_open?}
        flash={@flash}
        active_tab={@active_tab}
        filters_open?={@filters_open?}
        filters={@filters}
        current_level={@current_level}
        alternatives_empty?={@alternatives_empty?}
        alternatives_filtered_out?={@alternatives_filtered_out?}
        alternatives={@alternatives}
      />
    </section>
    """
  end

  attr(:id, :string, required: true)
  attr(:item, :map, required: true)
  attr(:current?, :boolean, default: false)

  def alternative(assigns) do
    ~H"""
    <div id={@id} class="home-alternative-row">
      <button
        id={"#{@id}-select"}
        type="button"
        phx-click={
          JS.set_attribute({"hidden", ""}, to: "#home-alternatives-panel")
          |> JS.remove_attribute("inert",
            to: "#home-summary, .home-workout-actions, #home-expansion-content"
          )
          |> JS.push("select_alternative")
        }
        data-vt={@item.kind == "plan" && "attach"}
        data-vt-from={@item.kind == "plan" && ".home-alternative-name"}
        phx-value-id={@item.source_id}
        phx-value-kind={@item.kind}
        aria-current={@current? && "true"}
        class="home-alternative"
      >
        <span class="home-alternative-name">{@item.name}</span>
        <span class="home-alternative-metadata">
          {duration_label(@item.duration_sec)} · {if is_nil(@item.reps),
            do: "Reps unknown",
            else: "#{@item.reps} reps"}
        </span>
      </button>
      <%!-- The first tap arms the trash in place; the second deletes. Past sessions stay. --%>
      <button
        :if={Map.get(@item, :owned?, false)}
        id={"home-delete-workout-#{@item.source_id}"}
        type="button"
        class={[
          "home-text-action home-icon-action home-delete-workout",
          @item.armed? && "home-delete-workout-armed"
        ]}
        aria-label={
          if(@item.armed?, do: "Confirm delete #{@item.name}", else: "Delete #{@item.name}")
        }
        aria-pressed={to_string(@item.armed?)}
        phx-click="delete_workout"
        phx-value-id={@item.source_id}
        title={if(@item.armed?, do: "Tap again to delete", else: "Delete workout")}
      >
        <.icon name="hero-trash" class="size-5" />
      </button>
    </div>
    """
  end

  attr(:slot, :map, required: true)

  attr(:arrival, :any,
    default: nil,
    doc: "a `HomeArrival`: the bar fills from where it stood before the session just saved"
  )

  def week_progress(assigns) do
    fill =
      case assigns.arrival do
        nil ->
          "width: #{progress_percent(assigns.slot)}%"

        arrival ->
          before = %{assigns.slot | completed_sec: arrival.before_sec}
          "width: #{progress_percent(assigns.slot)}%; --before: #{progress_percent(before)}%"
      end

    assigns = assign(assigns, :fill, fill)

    ~H"""
    <div id="home-week-progress">
      <div class="home-progress-labels">
        <span id="home-week-duration">
          {div(@slot.completed_sec, 60)} / {div(@slot.weekly_target_sec, 60)} min
        </span>
        <span id="home-week-dates">{BurpeeTrainerWeb.Fmt.week(@slot.week_start)}</span>
      </div>
      <div
        id="home-week-track"
        role="progressbar"
        aria-label="Weekly training progress"
        aria-valuemin="0"
        aria-valuemax={@slot.weekly_target_sec}
        aria-valuenow={min(@slot.completed_sec, @slot.weekly_target_sec)}
        aria-valuetext={"#{@slot.completed_sec} of #{@slot.weekly_target_sec} seconds completed"}
      >
        <span id="home-week-fill" class={@arrival && "home-week-fill-arrive"} style={@fill}></span>
      </div>
    </div>
    """
  end

  attr(:rows, :list, required: true)
  attr(:expanded, :any, required: true)

  attr(:compare, :list,
    default: nil,
    doc: "rows of the current workout; changed cells are marked"
  )

  def inspection(assigns) do
    show_move? = show_move?(assigns.rows)

    changes =
      case assigns.compare do
        nil ->
          %{}

        compare ->
          was = Enum.map(compare, &row_signature(&1, show_move?))

          assigns.rows
          |> Enum.with_index()
          |> Map.new(fn {row, index} ->
            {row.id, changed_cells(row_signature(row, show_move?), Enum.at(was, index))}
          end)
      end

    assigns = assign(assigns, show_move?: show_move?, changes: changes)

    ~H"""
    <div
      id="home-inspection"
      data-move={to_string(@show_move?)}
      role="region"
      tabindex="0"
      aria-label="Workout structure. Scroll horizontally if needed to read exact timings."
    >
      <table>
        <caption class="sr-only">
          Exact workout structure. Every is the seconds from the start of one rep to the next.
          Move, shown only when it differs, is the active seconds per burpee.
          Rest is the total pause after the last burpee finishes until the next set starts,
          including the final gap and any explicit recovery; a dash means no recovery.
          Repeats preserve the ordered sets, not authoring blocks.
        </caption>
        <thead>
          <tr>
            <th scope="col">Set</th>
            <th scope="col">Reps</th>
            <th scope="col">Every</th>
            <th :if={@show_move?} scope="col">Move</th>
            <th scope="col">Rest</th>
          </tr>
        </thead>
        <%= for row <- @rows do %>
          <% expanded? = row.count > 1 and MapSet.member?(@expanded, row.id) %>
          <% visible_units = if expanded?, do: Enum.take(row.units, 1), else: shared_units(row) %>
          <tbody id={row.id} data-expanded={row.count > 1 && to_string(expanded?)}>
            <%!-- A tap anywhere on a group row toggles it; the button keeps keyboard and screen-reader operation. --%>
            <tr
              id={"#{row.id}-event-#{hd(hd(row.units).paired).index}"}
              class={row.count > 1 && "home-group-row"}
              phx-click={row.count > 1 && "toggle_group"}
              phx-value-id={row.count > 1 && row.id}
            >
              <th scope="row">
                <button
                  :if={row.count > 1}
                  id={"#{row.id}-toggle"}
                  type="button"
                  class="home-group-toggle"
                  phx-click="toggle_group"
                  phx-value-id={row.id}
                  aria-expanded={to_string(expanded?)}
                  aria-controls={"#{row.id}-details"}
                  aria-describedby={"#{row.id}-prescription"}
                >
                  <%= if expanded? do %>
                    {set_number(@rows, hd(row.units))}
                  <% else %>
                    {set_range(@rows, row)}
                  <% end %>
                  <.icon name="hero-chevron-down" class="home-chevron" />
                </button>
                <span :if={row.count > 1} id={"#{row.id}-prescription"} class="sr-only">
                  {Enum.map_join(visible_units, "; ", &prescription_label/1)}
                </span>
                <span :if={row.count == 1}>{row_label(@rows, row)}</span>
              </th>
              <.prescription
                units={visible_units}
                show_move?={@show_move?}
                changed={Map.get(@changes, row.id, MapSet.new())}
              />
            </tr>
          </tbody>
          <tbody
            :if={row.count > 1}
            id={"#{row.id}-details"}
            class="home-group-rows"
            hidden={!expanded?}
          >
            <tr :for={unit <- Enum.drop(row.units, 1)} id={"#{row.id}-event-#{hd(unit.paired).index}"}>
              <th scope="row">{set_number(@rows, unit)}</th>
              <.prescription units={[unit]} show_move?={@show_move?} />
            </tr>
          </tbody>
        <% end %>
      </table>
    </div>
    """
  end

  attr(:units, :list, required: true)
  attr(:show_move?, :boolean, required: true)
  attr(:changed, :any, default: MapSet.new())

  defp prescription(assigns) do
    ~H"""
    <td class={["home-prescription-reps", MapSet.member?(@changed, :reps) && "home-changed"]}>
      <span :for={unit <- @units}>{work_value(unit, "reps")}</span>
    </td>
    <td class={["home-prescription-every", MapSet.member?(@changed, :every) && "home-changed"]}>
      <span :for={unit <- @units}>{cadence(unit)}</span>
    </td>
    <td
      :if={@show_move?}
      class={["home-prescription-move", MapSet.member?(@changed, :move) && "home-changed"]}
    >
      <span :for={unit <- @units}>{pace(unit)}</span>
    </td>
    <td class={["home-prescription-rest", MapSet.member?(@changed, :rest) && "home-changed"]}>
      <span :for={unit <- @units}>{recovery(unit)}</span>
    </td>
    """
  end

  # What a row shows when collapsed, cell by cell, so Review can mark what Edit changed.
  defp row_signature(row, show_move?) do
    units = shared_units(row)

    %{
      reps: Enum.map(units, &work_value(&1, "reps")),
      every: Enum.map(units, &cadence/1),
      move: if(show_move?, do: Enum.map(units, &pace/1), else: []),
      rest: Enum.map(units, &recovery/1)
    }
  end

  defp changed_cells(_now, nil), do: MapSet.new([:reps, :every, :move, :rest])

  defp changed_cells(now, was),
    do: now |> Map.keys() |> Enum.reject(&(now[&1] == was[&1])) |> MapSet.new()

  attr(:value, :string, required: true)
  attr(:was, :string, required: true)

  defp shape(%BurpeeTrainer.Workouts.WorkoutPlan{} = plan),
    do: BurpeeTrainer.Workouts.Shape.describe(plan.definition_json)

  defp shape(_video), do: nil

  defp totals(%BurpeeTrainer.Workouts.WorkoutPlan{} = plan),
    do: "#{duration_label(plan.target_duration_sec)} · #{plan.target_reps} reps"

  defp totals(%{burpee_count: nil} = video), do: duration_label(video.duration_sec)

  defp totals(video), do: "#{duration_label(video.duration_sec)} · #{video.burpee_count} reps"

  defp current_plan_id(%BurpeeTrainer.Workouts.WorkoutPlan{id: id}), do: id
  defp current_plan_id(_video), do: nil

  defp agent({:coach, agent}), do: agent

  # The coach opened on a new chat with the workout already named; the owner finishes the
  # sentence and the coach changes it through MCP. The app cannot send it for them.
  defp edit_prompt(%{item: item, workout: workout}, today) do
    day = if item.scheduled_on == today, do: "today", else: Date.to_iso8601(item.scheduled_on)

    "Edit the burpee workout queued for #{day}: #{workout.name} " <>
      "(queue item #{item.id} in the burpee trainer). Change it like this: "
  end

  defp catch_up_label(%{workouts: workouts, days: 1}), do: "#{workouts} workouts left, 1 day"

  defp catch_up_label(%{workouts: workouts, days: days}),
    do: "#{workouts} workouts left, #{days} days"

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

  @doc "A queued workout's name, a plan's or a video's."
  def workout_name(%{name: name}), do: name

  defp shared_units(row), do: Enum.take(row.units, div(length(row.units), row.count))

  defp prescription_label(unit),
    do:
      "#{work_value(unit, "reps")} reps · one every #{cadence(unit)} · #{pace(unit)} move · " <>
        recovery_label(unit)

  defp recovery_label(unit),
    do: if(recovery(unit) == "—", do: "No recovery", else: "#{recovery(unit)} rest")

  defp work(unit),
    do: Enum.find_value(unit.paired, &if(&1.program["kind"] == "work", do: &1.program))

  defp work_value(unit, key), do: if(work(unit), do: work(unit)[key], else: "—")

  defp cadence(unit),
    do: if(work(unit), do: scaled(work(unit)["sec_per_rep_us"], 1_000_000) <> "s", else: "—")

  defp recovery(unit) do
    explicit_ms =
      unit.paired
      |> Enum.filter(&(&1.program["kind"] == "rest"))
      |> Enum.reduce(0, &(&1.program["duration_ms"] + &2))

    tail_us =
      if event = work(unit) do
        active_end_us = (event["reps"] - 1) * event["sec_per_rep_us"] + event["sec_per_burpee_us"]
        # Compiler work timing is microsecond-exact; its float duration can contain
        # binary arithmetic noise. Recover that precision before subtracting.
        round(event["duration_sec"] * 1_000_000) - active_end_us
      else
        0
      end

    total_us = tail_us + explicit_ms * 1_000
    # Whole seconds: timing is planned to ±10s, so decimals here are noise.
    if total_us == 0,
      do: "—",
      else: BurpeeTrainer.Workouts.Shape.clock(round(total_us / 1_000_000))
  end

  defp pace(unit),
    do: if(work(unit), do: scaled(work(unit)["sec_per_burpee_us"], 1_000_000) <> "s", else: "—")

  # Move is only news when a rep's movement is shorter than the gap to the next one.
  defp show_move?(rows) do
    Enum.any?(rows, fn row ->
      Enum.any?(row.events, fn event ->
        event["kind"] == "work" and event["sec_per_rep_us"] != event["sec_per_burpee_us"]
      end)
    end)
  end

  defp row_label(_rows, %{trailing?: true}), do: "Final recovery"
  defp row_label(_rows, %{kind: :recovery}), do: "Recovery"
  defp row_label(rows, row), do: set_range(rows, row)

  @doc "A row's sets by number, as the table labels them: `5`, or `1–4` for a group."
  def set_range(rows, row) do
    case set_numbers(rows, row) do
      [] -> ""
      [one] -> "#{one}"
      numbers -> "#{Enum.min(numbers)}–#{Enum.max(numbers)}"
    end
  end

  @doc "The numbers of a row's sets, 1 for the workout's first."
  def set_numbers(rows, row),
    do: row.units |> Enum.filter(&work/1) |> Enum.map(&set_number(rows, &1))

  defp set_number(rows, unit) do
    rows
    |> Enum.flat_map(& &1.units)
    |> Enum.filter(&work/1)
    |> Enum.find_index(&(hd(&1.paired).index == hd(unit.paired).index))
    |> Kernel.+(1)
  end

  # Normal decimal output avoids exponent notation without rounding canonical timing.
  defp number(value) when is_integer(value), do: Integer.to_string(value)

  defp number(value),
    do: value |> Decimal.from_float() |> Decimal.normalize() |> Decimal.to_string(:normal)

  defp scaled(value, divisor),
    do:
      value
      |> Decimal.new()
      |> Decimal.div(divisor)
      |> Decimal.normalize()
      |> Decimal.to_string(:normal)

  @doc "A planned length as Home says it: `20 min`, or `2 min 30 s`."
  def duration_label(nil), do: "Duration unknown"
  def duration_label(seconds) when rem(seconds, 60) == 0, do: "#{div(seconds, 60)} min"
  def duration_label(seconds), do: "#{div(seconds, 60)} min #{rem(seconds, 60)} s"
  defp progress_percent(%{weekly_target_sec: 0}), do: "0"

  defp progress_percent(slot),
    do: number(min(100, max(0, slot.completed_sec * 100 / slot.weekly_target_sec)))
end
