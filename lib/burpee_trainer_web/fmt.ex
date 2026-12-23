defmodule BurpeeTrainerWeb.Fmt do
  @moduledoc """
  Small presentation helpers — duration formatting, burpee-type labels,
  etc. Kept separate from core_components to keep that module focused on
  UI primitives.
  """

  @doc """
  Format a duration in seconds as `M:SS` or `H:MM:SS`.
  """
  @spec duration_sec(number | nil) :: String.t()
  def duration_sec(nil), do: "—"

  def duration_sec(seconds) when is_number(seconds) do
    total = round(seconds)
    hours = div(total, 3600)
    minutes = div(rem(total, 3600), 60)
    secs = rem(total, 60)

    cond do
      hours > 0 ->
        :io_lib.format("~b:~2..0b:~2..0b", [hours, minutes, secs]) |> IO.iodata_to_binary()

      true ->
        :io_lib.format("~b:~2..0b", [minutes, secs]) |> IO.iodata_to_binary()
    end
  end

  @doc """
  Human-readable label for a burpee_type enum.
  """
  @spec burpee_type(atom | String.t() | nil) :: String.t()
  def burpee_type(:six_count), do: "Six-count"
  def burpee_type(:navy_seal), do: "Navy SEAL"
  def burpee_type("six_count"), do: "Six-count"
  def burpee_type("navy_seal"), do: "Navy SEAL"
  def burpee_type(_), do: "—"

  @doc "A burpee type in the middle of a line: `six-count`, `Navy SEAL`."
  @spec burpee_type_mid(atom | String.t()) :: String.t()
  def burpee_type_mid(type) when type in [:six_count, "six_count"], do: "six-count"
  def burpee_type_mid(type), do: burpee_type(type)

  @doc """
  Human-readable label for a level atom.
  """
  @spec level(atom) :: String.t()
  def level(:graduated), do: "Graduated"
  def level(:level_4), do: "Level 4"
  def level(:level_3), do: "Level 3"
  def level(:level_2), do: "Level 2"
  def level(:level_1d), do: "Level 1D"
  def level(:level_1c), do: "Level 1C"
  def level(:level_1b), do: "Level 1B"
  def level(:level_1a), do: "Level 1A"
  def level(_), do: "—"

  @doc "One line for a goal, the same on History and Coach: \"150 six-count burpees in 20 min by 9 Nov\", with the year only when it could be mistaken."
  @spec goal(map(), Date.t()) :: String.t()
  def goal(
        %{
          burpee_type: type,
          burpee_count_target: reps,
          duration_sec_target: sec,
          date_target: date
        },
        today \\ Date.utc_today()
      ),
      do:
        "#{reps} #{burpee_type_mid(type)} burpees in #{div(sec, 60)} min by #{goal_date(date, today)}"

  @doc "A goal's date: \"by 9 Nov\", with the year only when it could be mistaken."
  @spec goal_by(map(), Date.t()) :: String.t()
  def goal_by(%{date_target: date}, today \\ Date.utc_today()), do: "by #{goal_date(date, today)}"

  # In December "18 Jan" is next month's; only a date ten months off or more, or past, can be
  # taken for another year's.
  defp goal_date(%Date{} = date, today) do
    if date.year == today.year or Date.diff(date, today) in 0..300,
      do: Calendar.strftime(date, "%-d %b"),
      else: Calendar.strftime(date, "%-d %b %Y")
  end
end
