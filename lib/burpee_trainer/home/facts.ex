defmodule BurpeeTrainer.Home.Facts do
  @moduledoc "Everything Home needs to decide what to show, loaded once per render cycle."

  alias BurpeeTrainer.Home.Next

  @enforce_keys [:slot, :started_session, :next, :results, :agent]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          slot: map(),
          started_session: map() | nil,
          next: Next.t() | nil,
          results: map(),
          agent: String.t() | nil
        }
end
