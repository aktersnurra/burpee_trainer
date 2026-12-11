defmodule BurpeeTrainerWeb.CoachIconController do
  @moduledoc """
  A coach's icon for Home: the stored image (`Coach.Icons`), or a plain mark until one is
  stored. An SVG is served locked down, and only ever drawn as an image.
  """
  use BurpeeTrainerWeb, :controller

  alias BurpeeTrainer.Coach.{Icons, Provider}

  @plain """
  <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20" fill="#8a8983"><path fill-rule="evenodd" d="M2 10c0-3.967 3.69-7 8-7 4.31 0 8 3.033 8 7s-3.69 7-8 7a9.165 9.165 0 0 1-1.504-.123 5.976 5.976 0 0 1-3.935 1.107.75.75 0 0 1-.584-1.143 3.478 3.478 0 0 0 .522-1.756C2.979 13.825 2 12.025 2 10Z" clip-rule="evenodd"/></svg>
  """

  def show(conn, %{"provider" => raw}) do
    case Provider.parse(raw) do
      {:ok, provider} -> send_icon(conn, Icons.get(provider))
      :error -> send_resp(conn, 404, "")
    end
  end

  defp send_icon(conn, {:ok, %{mime: mime, data: data}}),
    do: conn |> put_resp_header("cache-control", "private, max-age=86400") |> image(mime, data)

  defp send_icon(conn, :error),
    do: conn |> put_resp_header("cache-control", "no-store") |> image("image/svg+xml", @plain)

  defp image(conn, mime, data) do
    conn
    |> put_resp_header("content-type", mime)
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("content-security-policy", "default-src 'none'; sandbox")
    |> send_resp(200, data)
  end
end
