defmodule BurpeeTrainer.Home.Next do
  @moduledoc "The planned queue item Home shows, with the workout it names."

  alias BurpeeTrainer.Queue.Item
  alias BurpeeTrainer.Workouts.{WorkoutPlan, WorkoutVideo}

  @enforce_keys [:item, :workout]
  defstruct @enforce_keys

  @type t :: %__MODULE__{item: Item.t(), workout: WorkoutPlan.t() | WorkoutVideo.t()}
end
