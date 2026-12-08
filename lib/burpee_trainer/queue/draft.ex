defmodule BurpeeTrainer.Queue.Draft do
  @moduledoc """
  A workout for a day, checked and not yet in the queue. Only these constructors build one,
  so `Queue.schedule/2` never sees a coach's workout without a reason and a review.
  """

  alias BurpeeTrainer.Coach.Rationale
  alias BurpeeTrainer.Queue.{Error, Item}

  @type t :: %__MODULE__{
          workout: Item.workout(),
          scheduled_on: Date.t(),
          source: Item.source(),
          reason: String.t() | nil,
          review: String.t() | nil
        }

  @enforce_keys [:workout, :scheduled_on, :source, :reason, :review]
  defstruct @enforce_keys

  defguardp is_workout(workout)
            when is_tuple(workout) and tuple_size(workout) == 2 and
                   elem(workout, 0) in [:plan, :video] and is_integer(elem(workout, 1))

  @doc "A workout the owner picked from the library."
  @spec manual(Item.workout(), Date.t()) :: t()
  def manual(workout, %Date{} = scheduled_on) when is_workout(workout),
    do: %__MODULE__{
      workout: workout,
      scheduled_on: scheduled_on,
      source: :manual,
      reason: nil,
      review: nil
    }

  @doc """
  A workout an agent queued. Its reason is one plain sentence shown on Home; its review is
  the agent's own criticism of the workout, one plain sentence the owner is not shown.
  """
  @spec coach(Item.workout(), Date.t(), agent :: String.t(), reason :: term(), review :: term()) ::
          {:ok, t()} | {:error, Error.t()}
  def coach(workout, %Date{} = scheduled_on, agent, reason, review)
      when is_workout(workout) and is_binary(agent) and agent != "" do
    with {:reason, {:ok, reason}} <- {:reason, Rationale.validate(reason)},
         {:review, {:ok, review}} <- {:review, Rationale.validate(review)} do
      {:ok,
       %__MODULE__{
         workout: workout,
         scheduled_on: scheduled_on,
         source: {:coach, agent},
         reason: reason,
         review: review
       }}
    else
      {:reason, {:error, message}} ->
        {:error, Error.new(:reason_invalid, %{message: message})}

      {:review, {:error, message}} ->
        {:error,
         Error.new(:review_invalid, %{message: String.replace(message, "rationale", "review")})}
    end
  end
end
