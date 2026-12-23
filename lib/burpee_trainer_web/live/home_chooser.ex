defmodule BurpeeTrainerWeb.HomeChooser do
  @moduledoc "The library: its tabs, filters and list, and what a tap on a row does; an ordinary module."

  use BurpeeTrainerWeb, :html
  import Phoenix.LiveView
  alias BurpeeTrainer.{Queue, Workouts}
  alias BurpeeTrainer.Coach.Catalog
  alias BurpeeTrainer.Queue.Draft
  alias BurpeeTrainer.Workouts.{Shape, WorkoutPlan, WorkoutVideo}
  alias BurpeeTrainerWeb.{HomeWorkspace, HomeLive}

  def handle_event("open_chooser", _, socket) do
    {:noreply,
     socket
     |> assign(chooser_open?: true, local_error: nil)
     |> refresh_alternatives()}
  end

  def handle_event("close_chooser", _, socket),
    do: {:noreply, assign(socket, chooser_open?: false)}

  def handle_event("tab", %{"tab" => tab}, socket) when tab in ["workouts", "videos"] do
    {:noreply,
     socket
     |> assign(active_tab: if(tab == "workouts", do: :workouts, else: :videos))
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
         |> assign(filters: Map.put(socket.assigns.filters, key, set))
         |> refresh_alternatives()}
    end
  end

  def handle_event("filter", _params, socket), do: {:noreply, socket}

  def handle_event("reset_filters", _, socket),
    do:
      {:noreply,
       socket
       |> assign(filters: Catalog.default_filters(socket.assigns.current_level))
       |> refresh_alternatives()}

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
        {:noreply, socket |> HomeWorkspace.show_next() |> go_home()}

      {:ok, item} ->
        HomeLive.start_result(
          socket,
          Queue.start(a.current_scope, item.id, a.start_client_session_id)
        )

      {:error, _} ->
        {:noreply,
         assign(socket,
           chooser_open?: false,
           local_error: "That workout is no longer available."
         )}
    end
  end

  defp select_alternative(socket, _kind, _id), do: {:noreply, socket}

  # The library opens over Progress too; the workout picked there shows on Home.
  defp go_home(%{assigns: %{workspace_screen: :history}} = socket),
    do: push_patch(socket, to: ~p"/")

  defp go_home(socket), do: socket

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
          |> Enum.map(&alternative_item/1)

        :videos ->
          source
          |> Catalog.filter(a.filters, &Catalog.video_level/1)
          |> Catalog.order_videos(a.current_level)
          |> Enum.map(&alternative_item/1)
      end

    put_alternatives(socket, items, source != [])
  end

  # The tab's whole list, before the filters.
  defp source(%{active_tab: :workouts} = a), do: Workouts.list_library(a.current_scope)
  defp source(%{active_tab: :videos}), do: BurpeeTrainer.Videos.list_home_videos()

  # `any?`: whether the tab has anything before the filters, so an empty list can say which.
  defp put_alternatives(socket, items, any?) do
    socket
    |> assign(alternatives_empty?: items == [], alternatives_filtered_out?: items == [] and any?)
    |> stream(:alternatives, items, reset: true)
  end

  defp alternative_item(%WorkoutPlan{} = plan) do
    %{
      id: "plan-#{plan.id}",
      source_id: plan.id,
      kind: :plan,
      name: plan.name,
      sets: plan.definition_json |> Shape.lines() |> Shape.summary(),
      burpee_type: plan.burpee_type,
      duration_sec: plan.target_duration_sec,
      reps: plan.target_reps
    }
  end

  defp alternative_item(%WorkoutVideo{} = video) do
    %{
      id: "video-#{video.id}",
      source_id: video.id,
      kind: :video,
      name: video.name,
      sets: "Video",
      burpee_type: video.burpee_type,
      duration_sec: video.duration_sec,
      reps: video.burpee_count
    }
  end
end
