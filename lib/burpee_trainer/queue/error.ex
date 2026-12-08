defmodule BurpeeTrainer.Queue.Error do
  @moduledoc "Why a queue operation changed nothing."

  @type code ::
          :reason_invalid
          | :review_invalid
          | :workout_unavailable
          | :item_not_found
          | :item_not_planned

  @type t :: %__MODULE__{code: code(), context: map()}

  @enforce_keys [:code, :context]
  defstruct @enforce_keys

  @spec new(code(), map()) :: t()
  def new(code, context) when is_atom(code) and is_map(context),
    do: %__MODULE__{code: code, context: context}
end
