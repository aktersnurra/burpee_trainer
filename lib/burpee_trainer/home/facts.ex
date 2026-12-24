defmodule BurpeeTrainer.Home.Facts do
  @moduledoc "Everything Home needs to decide what to show, loaded once per render cycle."

  alias BurpeeTrainer.Home.Next

  # `again`: a workout the owner picked by hand for a day already trained, still to be done.
  # `short_week_accepted?`: the owner chose to finish this week short of its target.
  @enforce_keys [
    :slot,
    :started_session,
    :next,
    :again,
    :days,
    :short_week_accepted?,
    :results
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          slot: map(),
          started_session: map() | nil,
          next: Next.t() | nil,
          again: Next.t() | nil,
          days: [BurpeeTrainer.WeekWindow.day()],
          short_week_accepted?: boolean(),
          results: map()
        }
end
