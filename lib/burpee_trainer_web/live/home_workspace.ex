defmodule BurpeeTrainerWeb.HomeWorkspace do
  @moduledoc "Workspace responsibility of the shared Home workspace; ordinary module."

  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.Home.Next
  alias BurpeeTrainer.Workouts.{Inspection, WorkoutPlan}
  alias BurpeeTrainerWeb.{HomeChooser, HomeLive}

  def assign_workspace(socket) do
    socket
    |> assign(
      expanded?: false,
      chooser_open?: false,
      delete_armed_id: nil,
      filters_open?: false,
      filters: BurpeeTrainer.Coach.Catalog.default_filters(socket.assigns.current_level),
      active_tab: :workouts,
      local_error: nil,
      expanded_groups: MapSet.new(),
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
    do: assign(socket, home_next: next, inspection_rows: inspection_rows(next.workout))

  def refresh_projection(socket), do: assign(socket, home_next: nil, inspection_rows: [])

  # After the owner picked or undid: Home is read again and the card starts fresh.
  def show_next(socket, expanded?) do
    socket
    |> HomeLive.assign_home()
    |> refresh_projection()
    |> assign(
      expanded?: expanded?,
      local_error: nil,
      expanded_groups: MapSet.new(),
      chooser_open?: false,
      delete_armed_id: nil,
      start_client_session_id: Ecto.UUID.generate()
    )
    |> HomeChooser.refresh_alternatives()
  end

  defp inspection_rows(%WorkoutPlan{} = plan), do: Inspection.rows(plan)
  defp inspection_rows(_video), do: []
end
