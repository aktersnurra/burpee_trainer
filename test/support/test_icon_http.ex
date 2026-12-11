defmodule BurpeeTrainer.TestIconHttp do
  @moduledoc "The web as a test sees it: the function it put under `:coach_icon_http`, or nothing."

  def get(url) do
    case Process.get(:coach_icon_http) do
      nil -> {:error, :offline}
      fun -> fun.(url)
    end
  end
end
