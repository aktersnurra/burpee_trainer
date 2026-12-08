defmodule BurpeeTrainerWeb.HomeChooser do
  @moduledoc "Chooser responsibility of the shared Home workspace; ordinary module."

  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.{Queue, Workouts}
  alias BurpeeTrainer.Coach.Catalog
  alias BurpeeTrainer.Queue.Draft
  alias BurpeeTrainerWeb.{HomeWorkspace, HomeLive}

  # With nothing planned the library is Home itself; there is no drawer to open.
  def handle_event("open_chooser", _, %{assigns: %{home_next: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("open_chooser", _, socket) do
    {:noreply,
     socket
     |> assign(chooser_open?: true, delete_armed_id: nil)
     |> refresh_alternatives()}
  end

  def handle_event("close_chooser", _, socket),
    do: {:noreply, assign(socket, chooser_open?: false, delete_armed_id: nil)}

  def handle_event("tab", %{"tab" => tab}, socket) when tab in ["workouts", "videos"] do
    {:noreply,
     socket
     |> assign(
       active_tab: if(tab == "workouts", do: :workouts, else: :videos),
       delete_armed_id: nil
     )
     |> refresh_alternatives()}
  end

  def handle_event("toggle_filters", _, socket),
    do: {:noreply, assign(socket, filters_open?: not socket.assigns.filters_open?)}

  # A type or level pill turns its filter on or off; the list follows at once.
  def handle_event("filter", %{"kind" => kind, "filter" => value}, socket)
      when kind in ["type", "level"] and is_binary(value) do
    {key, allowed} =
      if kind == "type",
        do: {:types, [:six_count, :navy_seal]},
        else: {:levels, BurpeeTrainer.Levels.all_levels()}

    case Enum.find(allowed, &(Atom.to_string(&1) == value)) do
      nil ->
        {:noreply, socket}

      choice ->
        set = Map.fetch!(socket.assigns.filters, key)

        set =
          if MapSet.member?(set, choice),
            do: MapSet.delete(set, choice),
            else: MapSet.put(set, choice)

        {:noreply,
         socket
         |> assign(filters: Map.put(socket.assigns.filters, key, set), delete_armed_id: nil)
         |> refresh_alternatives()}
    end
  end

  def handle_event("filter", _params, socket), do: {:noreply, socket}

  def handle_event("reset_filters", _, socket),
    do:
      {:noreply,
       socket
       |> assign(
         filters: Catalog.default_filters(socket.assigns.current_level),
         delete_armed_id: nil
       )
       |> refresh_alternatives()}

  def handle_event("toggle_group", %{"id" => id}, socket) do
    if Enum.any?(socket.assigns.inspection_rows, &(&1.id == id and &1.count > 1)) do
      set = socket.assigns.expanded_groups
      set = if MapSet.member?(set, id), do: MapSet.delete(set, id), else: MapSet.put(set, id)
      {:noreply, assign(socket, expanded_groups: set)}
    else
      {:noreply, socket}
    end
  end

  # The first tap on a workout's trash arms it, in place; the second deletes it.
  def handle_event("delete_workout", %{"id" => raw} = params, socket) when is_binary(raw) do
    case Integer.parse(raw) do
      {id, ""} when id != socket.assigns.delete_armed_id ->
        {:noreply, socket |> assign(delete_armed_id: id) |> refresh_alternatives()}

      _ ->
        delete_armed_workout(params, socket)
    end
  end

  def handle_event("select_alternative", %{"id" => id, "kind" => kind}, socket)
      when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> select_alternative(socket, kind, id)
      _ -> {:noreply, socket}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # A tap on a workout makes it today's, ahead of the coach's; a tap on a video starts it.
  defp select_alternative(socket, kind, id) when kind in ["plan", "video"] do
    a = socket.assigns
    workout = {if(kind == "plan", do: :plan, else: :video), id}

    case Queue.schedule(a.current_scope, Draft.manual(workout, a.slot.slot_date)) do
      {:ok, _item} when kind == "plan" ->
        {:noreply, HomeWorkspace.show_next(socket, true)}

      {:ok, item} ->
        HomeLive.start_result(
          socket,
          Queue.start(a.current_scope, item.id, a.start_client_session_id)
        )

      {:error, _} ->
        {:noreply, assign(socket, local_error: "That workout is no longer available.")}
    end
  end

  defp select_alternative(socket, _kind, _id), do: {:noreply, socket}

  defp delete_armed_workout(%{"id" => id}, socket) do
    with {id, ""} <- Integer.parse(id),
         {:ok, _archived} <- Workouts.archive_plan(socket.assigns.current_scope, id) do
      a = socket.assigns

      {:noreply,
       socket
       |> HomeLive.assign_home()
       |> HomeWorkspace.refresh_projection()
       |> assign(
         chooser_open?: true,
         delete_armed_id: nil,
         expanded?: a.expanded?,
         active_tab: a.active_tab
       )
       |> refresh_alternatives()}
    else
      _ ->
        socket =
          put_flash(
            socket,
            :error,
            "That workout could not be deleted. Your history is unchanged."
          )

        a = socket.assigns

        socket =
          if a.live_action == :home and a.chooser_open? do
            push_event(socket, "home_chooser_rejected", %{})
          else
            socket
          end

        {:noreply, socket}
    end
  end

  def refresh_alternatives(%{assigns: %{slot: nil}} = socket), do: socket

  def refresh_alternatives(socket) do
    a = socket.assigns
    source = source(a)

    items =
      case a.active_tab do
        :workouts ->
          source
          |> Catalog.filter(a.filters, &Catalog.plan_level/1)
          |> Catalog.order_plans(a.current_level)
          |> Enum.map(&alternative_item(&1, a.current_scope.user.id))

        :videos ->
          source
          |> Catalog.filter(a.filters, &Catalog.video_level/1)
          |> Catalog.order_videos(a.current_level)
          |> Enum.map(&alternative_item(&1, a.current_scope.user.id))
      end

    put_alternatives(socket, items, source != [])
  end

  # The tab's whole list, before the filters.
  defp source(%{active_tab: :workouts} = a), do: Workouts.list_library(a.current_scope)
  defp source(%{active_tab: :videos}), do: BurpeeTrainer.Videos.list_home_videos()

  # `any?`: whether the tab has anything before the filters, so an empty list can say which.
  defp put_alternatives(socket, items, any?) do
    armed = socket.assigns.delete_armed_id
    items = Enum.map(items, &Map.put(&1, :armed?, &1.kind == :plan and &1.source_id == armed))

    socket
    |> assign(alternatives_empty?: items == [], alternatives_filtered_out?: items == [] and any?)
    |> stream(:alternatives, items, reset: true)
  end

  defp alternative_item(%BurpeeTrainer.Workouts.WorkoutPlan{} = plan, user_id) do
    %{
      id: "plan-#{plan.id}",
      source_id: plan.id,
      kind: :plan,
      name: plan.name,
      owned?: plan.user_id == user_id and plan.state == :published,
      duration_sec: plan.target_duration_sec,
      reps: plan.target_reps
    }
  end

  defp alternative_item(%BurpeeTrainer.Workouts.WorkoutVideo{} = video, _user_id) do
    %{
      id: "video-#{video.id}",
      source_id: video.id,
      kind: :video,
      name: video.name,
      duration_sec: video.duration_sec,
      reps: video.burpee_count
    }
  end
end
