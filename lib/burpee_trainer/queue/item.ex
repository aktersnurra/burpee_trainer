defmodule BurpeeTrainer.Queue.Item do
  @moduledoc """
  A dated workout in the owner's queue. An agent exists only inside a coach source and a
  session only inside a done status, so neither can be present where it has no meaning.
  `review` is the coach's own criticism of the workout, written before it queued it; the
  owner is never shown it.
  """

  @type workout :: {:plan, pos_integer()} | {:video, pos_integer()}
  @type source :: :manual | {:coach, agent :: String.t()}
  @type status :: :planned | {:done, session_id :: pos_integer()} | :undone | :skipped

  @type t :: %__MODULE__{
          id: pos_integer(),
          workout: workout(),
          scheduled_on: Date.t(),
          source: source(),
          reason: String.t() | nil,
          review: String.t() | nil,
          status: status()
        }

  @enforce_keys [:id, :workout, :scheduled_on, :source, :reason, :review, :status]
  defstruct @enforce_keys
end
