defmodule BurpeeTrainer.Coach.Policy.Week do
  @moduledoc """
  One local training week and its target.

  The sign-up week is pro-rated to 20 minutes per remaining day (capped at the full target);
  every other week has the full target. Callers read the fields; nothing else asks whether a
  user is new.
  """

  @enforce_keys [:start, :target_sec]
  defstruct @enforce_keys

  @type t :: %__MODULE__{start: Date.t(), target_sec: pos_integer()}

  @full_target_sec 4_800
  @session_sec 1_200

  @doc "The length of a session unless there is a reason for another."
  @spec session_sec() :: pos_integer()
  def session_sec, do: @session_sec

  @doc "The week starting on `week_start` for a user who signed up on `sign_up_date`."
  @spec new(Date.t(), Date.t()) :: t()
  def new(%Date{} = sign_up_date, %Date{} = week_start),
    do: week(Date.beginning_of_week(sign_up_date) == week_start, sign_up_date, week_start)

  defp week(true = _sign_up_week, sign_up_date, week_start) do
    days_left = Date.diff(Date.end_of_week(sign_up_date), sign_up_date) + 1
    %__MODULE__{start: week_start, target_sec: min(@session_sec * days_left, @full_target_sec)}
  end

  defp week(false, _sign_up_date, week_start),
    do: %__MODULE__{start: week_start, target_sec: @full_target_sec}
end
