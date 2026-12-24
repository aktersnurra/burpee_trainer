defmodule BurpeeTrainerWeb.HomeWorkspace do
  @moduledoc "The workout Home shows next, and how the library stands; an ordinary module."

  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.Home.Next
  alias BurpeeTrainerWeb.{HomeChooser, HomeLive}

  def assign_workspace(socket) do
    socket
    |> assign(
      expanded?: false,
      chooser_open?: false,
      plan_day: nil,
      filters_open?: false,
      filters: BurpeeTrainer.Coach.Catalog.default_filters(socket.assigns.current_level),
      active_tab: :workouts,
      local_error: nil,
      alternatives_empty?: true,
      alternatives_filtered_out?: false
    )
    |> stream(:alternatives, [], dom_id: &"home-alternative-#{&1.id}")
    |> refresh_projection()
    |> HomeChooser.refresh_alternatives()
  end

  # The planned item Home shows, from the one facts load. Observation must not reset
  # expansion or the start token.
  def refresh_projection(%{assigns: %{home_state: {:planned, %Next{} = next}}} = socket),
    do: assign(socket, home_next: next)

  def refresh_projection(socket), do: assign(socket, home_next: nil)

  # After the owner picked: Home is read again and the workout starts fresh.
  def show_next(socket) do
    socket
    |> HomeLive.assign_home()
    |> refresh_projection()
    |> assign(
      expanded?: false,
      local_error: nil,
      chooser_open?: false,
      plan_day: nil,
      start_client_session_id: Ecto.UUID.generate()
    )
    |> HomeChooser.refresh_alternatives()
  end
end
