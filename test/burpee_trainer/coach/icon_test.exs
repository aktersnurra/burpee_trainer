defmodule BurpeeTrainer.Coach.IconTest do
  use ExUnit.Case, async: true

  alias BurpeeTrainer.Coach.Icon

  @png <<137, 80, 78, 71, 13, 10, 26, 10, 0, 0>>

  test "an assistant's own icons: an inline one is read, a web address is kept, anything else is dropped" do
    icons = [
      %{"src" => "javascript:alert(1)"},
      %{"src" => "http://example.com/a.png"},
      %{"src" => "https://example.com/a.png", "mimeType" => "image/png"},
      %{"src" => "data:image/png;base64," <> Base.encode64(@png)},
      %{"src" => "data:text/html;base64," <> Base.encode64("<p>")},
      "nonsense"
    ]

    assert Icon.from_client(icons) == [
             {:url, "https://example.com/a.png"},
             {:image, %{mime: "image/png", data: @png}}
           ]

    assert Icon.from_client(nil) == []
    assert Icon.from_client(%{"src" => "https://example.com/a.png"}) == []
  end

  test "a site's page: the touch icon comes first, then a PNG, then the rest, as full addresses" do
    html = """
    <head>
    <link rel="stylesheet" href="/a.css">
    <link rel="icon" href="/cdn/favicon.svg" type="image/svg+xml"/>
    <link rel="icon" href="/cdn/favicon-48.png" type="image/png" sizes="48x48"/>
    <link href='https://cdn.example.com/touch.png' rel='apple-touch-icon' sizes="180x180"/>
    <link rel="icon" href="http://insecure.example.com/x.png">
    </head>
    """

    assert Icon.links(html, "https://chat.example.com/") == [
             "https://cdn.example.com/touch.png",
             "https://chat.example.com/cdn/favicon-48.png",
             "https://chat.example.com/cdn/favicon.svg"
           ]

    assert Icon.links("<html></html>", "https://chat.example.com/") == []
  end

  test "only a small image is accepted" do
    assert Icon.accept("image/png; charset=binary", @png) ==
             {:ok, %{mime: "image/png", data: @png}}

    assert Icon.accept("text/html", "<html>") == :error
    assert Icon.accept("image/png", "") == :error
    assert Icon.accept("image/png", :binary.copy(<<0>>, Icon.max_bytes() + 1)) == :error
  end
end
