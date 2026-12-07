defmodule BurpeeTrainer.Home.State do
  @moduledoc """
  Pure: facts to the one thing Home shows. A session in progress comes first, then a day
  already trained, then the next planned item; with nothing planned Home is the library.
  """

  alias BurpeeTrainer.Home.{Facts, Next}

  @type t ::
          {:resume, map()}
          | {:done_today, map()}
          | {:planned, Next.t()}
          | :library

  @spec derive(Facts.t()) :: t()
  def derive(%Facts{started_session: %{} = session}), do: {:resume, session}

  def derive(%Facts{slot: %{home_state: :done_today}, results: results}),
    do: {:done_today, results}

  def derive(%Facts{next: %Next{} = next}), do: {:planned, next}
  def derive(%Facts{}), do: :library

  @spec primary_action(t()) :: :resume | :start | :choose | :insights
  def primary_action({:resume, _}), do: :resume
  def primary_action({:planned, _}), do: :start
  def primary_action(:library), do: :choose
  def primary_action({:done_today, _}), do: :insights
end
