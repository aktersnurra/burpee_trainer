defmodule BurpeeTrainer.Home.Facts do
  @moduledoc "Everything Home needs to decide what to show, loaded once per render cycle."

  alias BurpeeTrainer.Home.Next

  @enforce_keys [:slot, :started_session, :next, :week_left, :results]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          slot: map(),
          started_session: map() | nil,
          next: Next.t() | nil,
          week_left: non_neg_integer(),
          results: map()
        }
end
