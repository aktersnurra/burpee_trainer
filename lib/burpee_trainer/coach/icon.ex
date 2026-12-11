defmodule BurpeeTrainer.Coach.Icon do
  @moduledoc """
  Where a coach's icon can come from, and what counts as one: the icons an MCP client gives
  in `initialize` (`clientInfo.icons`), the icon links in its site's page, and the check an
  image passes before it is stored. Pure; `Coach.Icons` does the fetching and storing.
  """

  @type image :: %{mime: String.t(), data: binary()}
  @type source :: {:image, image()} | {:url, String.t()}

  @max_bytes 200_000
  @mimes ~w[image/png image/svg+xml image/webp image/jpeg image/x-icon image/vnd.microsoft.icon]

  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc "The usable icons among those an MCP client sent, in its order: inline images and https addresses."
  @spec from_client(term()) :: [source()]
  def from_client(icons) when is_list(icons), do: Enum.flat_map(icons, &client_source/1)
  def from_client(_icons), do: []

  defp client_source(%{"src" => "https://" <> _ = url}), do: [{:url, url}]

  defp client_source(%{"src" => "data:" <> rest}) do
    with [head, encoded] <- String.split(rest, ",", parts: 2),
         [mime, "base64"] <- String.split(head, ";"),
         {:ok, data} <- Base.decode64(encoded),
         {:ok, image} <- accept(mime, data) do
      [{:image, image}]
    else
      _ -> []
    end
  end

  defp client_source(_icon), do: []

  @doc "The https addresses of the icons a page links to: the touch icon first, then PNGs, then the rest."
  @spec links(String.t(), String.t()) :: [String.t()]
  def links(html, base) when is_binary(html) and is_binary(base) do
    ~r/<link\b[^>]*>/i
    |> Regex.scan(html)
    |> Enum.flat_map(fn [tag] ->
      with rel when is_binary(rel) <- attribute(tag, "rel"),
           true <- String.contains?(String.downcase(rel), "icon"),
           href when is_binary(href) <- attribute(tag, "href"),
           "https://" <> _ = url <- base |> URI.merge(href) |> URI.to_string() do
        [{rank(String.downcase(rel), String.downcase(href)), url}]
      else
        _ -> []
      end
    end)
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(&elem(&1, 1))
  end

  defp attribute(tag, name) do
    case Regex.run(~r/\b#{name}\s*=\s*(?:"([^"]*)"|'([^']*)')/i, tag) do
      [_, value] -> value
      [_, "", value] -> value
      _ -> nil
    end
  end

  defp rank(rel, href) do
    cond do
      String.contains?(rel, "apple-touch-icon") -> 0
      String.ends_with?(href, ".png") -> 1
      true -> 2
    end
  end

  @doc "An image small enough to store, from a response's content type and body."
  @spec accept(term(), term()) :: {:ok, image()} | :error
  def accept(content_type, data)
      when is_binary(content_type) and is_binary(data) and byte_size(data) in 1..@max_bytes do
    mime = content_type |> String.split(";") |> hd() |> String.trim() |> String.downcase()
    if mime in @mimes, do: {:ok, %{mime: mime, data: data}}, else: :error
  end

  def accept(_content_type, _data), do: :error
end
