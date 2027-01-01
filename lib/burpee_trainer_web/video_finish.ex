defmodule BurpeeTrainerWeb.VideoFinish do
  @moduledoc """
  A video's finish screen as the device keeps it (`assets/js/hooks/video_finish.mjs`). The
  browser sends it at every join, so a finish screen lost with its connection or its page
  opens again as it was, and a video that ended offline still reaches it. It comes from the
  device, so every field is checked; what does not fit is left out.
  """

  alias BurpeeTrainerWeb.SessionComponents

  @moods Enum.map(SessionComponents.mood_options(), &elem(&1, 1))
  @tags Enum.map(SessionComponents.tag_options(), &elem(&1, 1))

  @doc "The fields of this session's finish screen in a join's connect params, or `nil`."
  @spec from_connect_params(map() | nil, pos_integer()) :: map() | nil
  def from_connect_params(%{"video_finish" => %{"session_id" => id} = finish}, id) do
    for {key, value} <- finish, field = field(key, value), into: %{}, do: field
  end

  def from_connect_params(_params, _session_id), do: nil

  @doc "What the device keeps of a finish screen's assigns."
  @spec to_device(map()) :: map()
  def to_device(assigns) do
    %{
      session_id: assigns.workout_session.id,
      watched_sec: assigns.watched_sec,
      counted_reps: assigns.counted_reps,
      reps: assigns.reps,
      mood: assigns.mood,
      tags: assigns.tags,
      note: assigns.note
    }
  end

  defp field("watched_sec", sec) when is_integer(sec) and sec >= 0, do: {:watched_sec, sec}
  defp field("counted_reps", n) when is_integer(n) and n >= 0, do: {:counted_reps, n}
  defp field("reps", n) when is_integer(n) and n >= 0, do: {:reps, n}
  defp field("mood", mood) when mood in @moods, do: {:mood, mood}
  defp field("tags", tags) when is_list(tags), do: {:tags, Enum.filter(@tags, &(&1 in tags))}
  defp field("note", note) when is_binary(note), do: {:note, note}
  defp field(_key, _value), do: nil
end
