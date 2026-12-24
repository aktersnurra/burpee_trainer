defmodule BurpeeTrainer.Home.Next do
  @moduledoc "The planned queue item Home shows, with the workout it names."

  alias BurpeeTrainer.Queue.Item
  alias BurpeeTrainer.Workouts.{WorkoutPlan, WorkoutVideo}

  @enforce_keys [:item, :workout]
  defstruct @enforce_keys

  @type t :: %__MODULE__{item: Item.t(), workout: WorkoutPlan.t() | WorkoutVideo.t()}

  @doc "How long its workout is planned to take."
  @spec duration_sec(t()) :: non_neg_integer()
  def duration_sec(%__MODULE__{workout: %WorkoutVideo{duration_sec: seconds}}), do: seconds
  def duration_sec(%__MODULE__{workout: %{target_duration_sec: seconds}}), do: seconds
end
