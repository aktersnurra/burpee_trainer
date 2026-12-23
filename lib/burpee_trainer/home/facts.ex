defmodule BurpeeTrainer.Home.Facts do
  @moduledoc "Everything Home needs to decide what to show, loaded once per render cycle."

  alias BurpeeTrainer.Home.Next

  # `again`: a workout the owner picked by hand for a day already trained, still to be done.
  @enforce_keys [:slot, :started_session, :next, :again, :week_left, :days, :results]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          slot: map(),
          started_session: map() | nil,
          next: Next.t() | nil,
          again: Next.t() | nil,
          week_left: non_neg_integer(),
          days: [BurpeeTrainer.WeekWindow.day()],
          results: map()
        }
end
