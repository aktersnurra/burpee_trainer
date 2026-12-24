defmodule BurpeeTrainerWeb.NavBar do
  @moduledoc """
  The bar at the foot of Home and Progress: home, workouts, play, stats and the coach, always in
  the same places. Play splits into the camera and the warm-up and starts by itself after a few
  seconds (`assets/js/hooks/nav_bar.mjs`); once the day is trained, or with nothing planned, it
  is an outline that opens the library. The coach opens in a new chat with the screen's question
  typed; with two coaches, a long press or a right-click changes which one.
  """

  use BurpeeTrainerWeb, :html

  import BurpeeTrainerWeb.HomeWorkoutComponents,
    only: [open_chooser: 0, close_chooser: 0, hide_chooser: 0, plan_week_prompt: 0]

  alias BurpeeTrainer.Coach.Provider
  alias BurpeeTrainer.Home.Next

  attr(:screen, :atom, required: true, values: [:home, :history])
  attr(:home_state, :any, required: true, doc: "`Home.State.t()`, nil when it could not be read")
  attr(:today, :any, required: true)
  attr(:chooser_open?, :boolean, required: true)
  attr(:start_choices, :map, required: true)
  attr(:start_client_session_id, :string, required: true)
  attr(:coaches, :list, required: true, doc: "the account's coaches, the default first")
  attr(:message, :any, default: nil, doc: "why the last tap did nothing")

  def nav_bar(assigns) do
    ask = ask(assigns.screen, assigns.home_state, assigns.today)
    current = if assigns.chooser_open?, do: :workouts, else: assigns.screen
    assigns = assign(assigns, ask: ask, current: current, play: play_kind(assigns.home_state))

    ~H"""
    <nav
      id="nav-bar"
      class="nav-bar"
      aria-label="Main"
      phx-hook="NavBar"
      phx-mounted={JS.ignore_attributes(["data-play", "data-tapped", "data-asking"])}
    >
      <p :if={@message} id="nav-message" role="alert" class="nav-message">{@message}</p>
      <span id="nav-status" role="status" class="sr-only" phx-update="ignore"></span>
      <i class="nav-flood" aria-hidden="true"><b class="nav-fuse"></b></i>
      <.link
        id="nav-home"
        patch={~p"/"}
        phx-click={hide_chooser()}
        data-vt={@screen == :history && "back"}
        data-nav="home"
        class="nav-item nav-home"
        aria-label="Home"
        aria-current={@current == :home && "page"}
      >
        <.nav_icon name={:home} />
      </.link>
      <button
        id="nav-workouts"
        type="button"
        phx-click={if(@chooser_open?, do: close_chooser(), else: open_chooser())}
        disabled={is_nil(@home_state) or match?({:resume, _}, @home_state)}
        data-nav="workouts"
        class="nav-item nav-workouts"
        aria-label="Workouts"
        aria-haspopup="dialog"
        aria-controls="home-alternatives-panel"
        aria-current={@current == :workouts && "true"}
      >
        <.nav_icon name={:workouts} />
      </button>
      <div class="nav-go">
        <.start_choice choice="camera" pressed={@start_choices["camera"]} />
        <.start_choice choice="warmup" pressed={@start_choices["warmup"]} />
        <.play
          kind={@play}
          home_state={@home_state}
          start_client_session_id={@start_client_session_id}
        />
      </div>
      <.link
        id="nav-progress"
        patch={~p"/progress"}
        phx-click={hide_chooser()}
        data-vt={@screen == :home && "forward"}
        data-nav="progress"
        class="nav-item nav-progress"
        aria-label="Progress"
        aria-current={@current == :history && "page"}
      >
        <.nav_icon name={:progress} />
      </.link>
      <.coach coaches={@coaches} ask={@ask} />
    </nav>
    """
  end

  # What play does: starts or resumes after its count, or opens the library.
  defp play_kind({:planned, _}), do: :start
  defp play_kind({:resume, _}), do: :resume
  defp play_kind(_state), do: :choose

  attr(:kind, :atom, required: true)
  attr(:home_state, :any, required: true)
  attr(:start_client_session_id, :string, required: true)

  defp play(%{kind: :start} = assigns) do
    ~H"""
    <button
      id="home-action"
      type="button"
      data-primary-action="start"
      data-arms
      phx-click="start_workout"
      phx-value-client_session_id={@start_client_session_id}
      class="nav-play"
      aria-label="Start workout"
    >
      <.icon name="hero-play-solid" class="size-6" />
    </button>
    """
  end

  defp play(%{kind: :resume, home_state: {:resume, session}} = assigns) do
    assigns = assign(assigns, session: session)

    ~H"""
    <button
      id="resume-recommended-workout"
      type="button"
      data-primary-action="resume"
      data-arms
      phx-click="resume_recommendation"
      phx-value-session-id={@session.id}
      class="nav-play"
    >
      <.icon name="hero-play-solid" class="size-6" />
      <%!-- Named for screen readers; HomePendingSession says "Review & save" for a draft. --%>
      <span id="home-resume-action-label" class="sr-only" phx-update="ignore">Resume</span>
    </button>
    """
  end

  defp play(assigns) do
    ~H"""
    <button
      id="home-choose"
      type="button"
      data-primary-action="choose"
      phx-click={open_chooser()}
      disabled={is_nil(@home_state)}
      class="nav-play nav-play-quiet"
      aria-label="Choose a workout"
      aria-haspopup="dialog"
      aria-controls="home-alternatives-panel"
    >
      <.icon name="hero-play-solid" class="size-6" />
    </button>
    """
  end

  @start_choices %{
    "camera" => {"Camera", "hero-video-camera-slash", "hero-video-camera-solid"},
    "warmup" => {"Warm-up", "hero-fire", "hero-fire-solid"}
  }

  attr(:choice, :string, required: true, values: Map.keys(@start_choices))
  attr(:pressed, :boolean, required: true)

  # A start toggle that comes out of play, as the device remembers it (`StartChoices`). The
  # server renders it and leaves it to its hook.
  defp start_choice(assigns) do
    {label, off, on} = Map.fetch!(@start_choices, assigns.choice)
    assigns = assign(assigns, label: label, off: off, on: on)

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
      class="nav-choice"
    >
      <span data-when="on"><.icon name={@on} class="size-6" /></span>
      <span data-when="off"><.icon name={@off} class="size-6" /></span>
    </button>
    """
  end

  attr(:coaches, :list, required: true)
  attr(:ask, :map, required: true)

  defp coach(%{coaches: [default | _]} = assigns) do
    assigns =
      assign(assigns,
        default: default,
        name: Provider.name(default),
        choice?: match?([_, _ | _], assigns.coaches)
      )

    ~H"""
    <a
      id="nav-coach"
      href={Provider.chat_url(@default, @ask.prompt)}
      target="_blank"
      rel="noopener"
      phx-hook="CoachLink"
      data-open-menu={@choice? && toggle_coach_menu()}
      class="nav-coach"
      aria-label={"#{@ask.label}: opens #{@name} with this typed"}
      aria-haspopup={@choice? && "menu"}
      aria-controls={@choice? && "nav-coach-menu"}
    >
      <.coach_icon provider={@default} />
      <span class="nav-coach-ask" aria-hidden="true">{@ask.label}</span>
    </a>
    <div
      :if={@choice?}
      id="nav-coach-menu"
      class="nav-coach-menu"
      role="menu"
      aria-label="Coach"
      hidden
      phx-click-away={close_coach_menu()}
      phx-window-keydown={close_coach_menu()}
      phx-key="escape"
    >
      <button
        :for={coach <- @coaches}
        type="button"
        role="menuitemradio"
        aria-checked={to_string(coach == @default)}
        phx-click={close_coach_menu() |> JS.push("set_coach")}
        phx-value-coach={coach}
      >
        <.coach_icon provider={coach} />
        <span>{Provider.name(coach)}</span>
        <.icon :if={coach == @default} name="hero-check-mini" class="size-4" />
      </button>
    </div>
    """
  end

  defp toggle_coach_menu do
    JS.remove_attribute("hidden", to: "#nav-coach-menu")
    |> JS.focus_first(to: "#nav-coach-menu")
  end

  defp close_coach_menu, do: JS.set_attribute({"hidden", ""}, to: "#nav-coach-menu")

  attr(:provider, :atom, required: true)

  # Claude's mark ships with the app; another coach's is the one stored when it connected
  # (`CoachIconController` serves it, or a plain mark until there is one).
  defp coach_icon(%{provider: :claude} = assigns) do
    ~H"""
    <img src={~p"/images/agents/claude.png"} alt="" width="24" height="24" class="nav-coach-icon" />
    """
  end

  defp coach_icon(assigns) do
    ~H"""
    <img src={~p"/coach-icons/#{@provider}"} alt="" width="24" height="24" class="nav-coach-icon" />
    """
  end

  # What the coach is asked from each screen. The app cannot send it: the owner finishes the
  # sentence, and the coach acts through MCP.
  defp ask(:history, _state, _today),
    do: %{
      label: "My last twelve weeks",
      prompt: "Look at my last twelve weeks in the burpee trainer. What should I work on?"
    }

  defp ask(:home, {:planned, %Next{item: item, workout: workout}}, today) do
    day = if item.scheduled_on == today, do: "today", else: Date.to_iso8601(item.scheduled_on)

    %{
      label: "About #{workout.name}",
      prompt:
        "Edit the burpee workout queued for #{day}: #{workout.name} " <>
          "(queue item #{item.id} in the burpee trainer). Change it like this: "
    }
  end

  defp ask(:home, {:resume, session}, _today),
    do: %{
      label: "About this workout",
      prompt:
        "About the burpee session I have in progress (session #{session.id} in the burpee trainer): "
    }

  defp ask(:home, {:done_today, results}, _today) do
    which =
      case results.today do
        [session | _] -> " (session #{session.id} in the burpee trainer)"
        [] -> ""
      end

    %{
      label: "How today went",
      prompt:
        "Review today's burpee session#{which}. How did it go against the plan, " <>
          "where did I fade, and what does that mean for my next workout?"
    }
  end

  defp ask(:home, :unplanned, _today),
    do: %{label: "Plan my week", prompt: plan_week_prompt()}

  defp ask(:home, _library_or_unread, _today),
    do: %{
      label: "Plan today",
      prompt: "Plan my burpee workout for today in the burpee trainer."
    }

  attr(:name, :atom, required: true)

  # Each icon twice: its outline, and the solid that fills it from below on the current screen.
  # The parts are named so a tap can move them.
  defp nav_icon(assigns) do
    ~H"""
    <svg
      :for={kind <- ["nav-outline", "nav-solid"]}
      class={kind}
      viewBox="0 0 24 24"
      width="24"
      height="24"
      fill="none"
      stroke="currentColor"
      stroke-width="1.5"
      stroke-linecap="round"
      stroke-linejoin="round"
      aria-hidden="true"
    >
      <.nav_shape name={@name} />
    </svg>
    """
  end

  defp nav_shape(%{name: :home} = assigns) do
    ~H"""
    <path
      class="nav-fill"
      stroke="none"
      d="M12 2.9 3.6 11.3 4.5 12v7.88c0 .62.5 1.12 1.12 1.12H9.75v-4.88c0-.62.5-1.12 1.12-1.12h2.26c.62 0 1.12.5 1.12 1.12V21h4.13c.62 0 1.12-.5 1.12-1.12V12l.9-.7z"
    />
    <path d="m2.25 12 8.95-8.95a1.12 1.12 0 0 1 1.6 0L21.75 12M4.5 9.75v10.13c0 .62.5 1.12 1.12 1.12H9.75v-4.88c0-.62.5-1.12 1.12-1.12h2.26c.62 0 1.12.5 1.12 1.12V21h4.13c.62 0 1.12-.5 1.12-1.12V9.75" />
    """
  end

  defp nav_shape(%{name: :workouts} = assigns) do
    ~H"""
    <rect class="nav-fill nav-part-0" x="3.75" y="4.5" width="16.5" height="4" rx="2" />
    <path class="nav-part-1" d="M3.75 12h16.5" />
    <path class="nav-part-2" d="M3.75 15.75h16.5" />
    <path class="nav-part-3" d="M3.75 19.5h16.5" />
    """
  end

  defp nav_shape(%{name: :progress} = assigns) do
    ~H"""
    <rect class="nav-fill nav-part-0" x="3" y="13" width="4.5" height="8" rx="1.1" />
    <rect class="nav-fill nav-part-1" x="9.75" y="8.5" width="4.5" height="12.5" rx="1.1" />
    <rect class="nav-fill nav-part-2" x="16.5" y="4" width="4.5" height="17" rx="1.1" />
    """
  end
end
