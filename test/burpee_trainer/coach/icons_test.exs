defmodule BurpeeTrainer.Coach.IconsTest do
  use BurpeeTrainer.DataCase, async: false

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Coach.Icons

  @png <<137, 80, 78, 71, 13, 10, 26, 10, 1>>
  @site_png <<137, 80, 78, 71, 13, 10, 26, 10, 2>>
  @page ~s(<link rel="apple-touch-icon" href="/touch.png">)

  defp site(url) do
    send(self(), {:fetched, url})

    case url do
      "https://chatgpt.com/" -> {:ok, "text/html", @page}
      "https://chatgpt.com/touch.png" -> {:ok, "image/png", @site_png}
      "https://cdn.example.com/own.png" -> {:ok, "image/png", @png}
      _ -> {:error, :not_found}
    end
  end

  setup do
    Process.put(:coach_icon_http, &site/1)
    :ok
  end

  test "the icon the assistant sends is stored, and its site is not asked" do
    icons = [%{"src" => "data:image/png;base64," <> Base.encode64(@png)}]
    assert Icons.ensure(:chatgpt, icons) == :ok
    assert Icons.get(:chatgpt) == {:ok, %{mime: "image/png", data: @png}}
    refute_received {:fetched, _}
  end

  test "an icon the assistant names by address is fetched" do
    assert Icons.ensure(:chatgpt, [%{"src" => "https://cdn.example.com/own.png"}]) == :ok
    assert Icons.get(:chatgpt) == {:ok, %{mime: "image/png", data: @png}}
  end

  test "with none sent, or none that can be read, the icon comes from the assistant's site" do
    assert Icons.ensure(:chatgpt, [%{"src" => "https://cdn.example.com/gone.png"}]) == :ok
    assert Icons.get(:chatgpt) == {:ok, %{mime: "image/png", data: @site_png}}
  end

  test "a stored icon is kept: nothing is fetched again" do
    assert Icons.ensure(:chatgpt, nil) == :ok
    assert_received {:fetched, "https://chatgpt.com/"}
    assert_received {:fetched, "https://chatgpt.com/touch.png"}
    assert Icons.ensure(:chatgpt, [%{"src" => "https://cdn.example.com/own.png"}]) == :ok
    refute_received {:fetched, _}
    assert Icons.get(:chatgpt) == {:ok, %{mime: "image/png", data: @site_png}}
  end

  test "when nothing can be fetched nothing is stored" do
    Process.put(:coach_icon_http, fn _url -> {:error, :offline} end)
    assert Icons.ensure(:chatgpt, nil) == {:error, :no_icon}
    assert Icons.get(:chatgpt) == :error
  end

  test "an assistant that connects through MCP gets its icon" do
    scope = Scope.for_user(user_fixture())

    request = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "initialize",
      "params" => %{
        "protocolVersion" => "2025-06-18",
        "clientInfo" => %{
          "name" => "ChatGPT",
          "icons" => [%{"src" => "data:image/png;base64," <> Base.encode64(@png)}]
        }
      }
    }

    assert {:reply, %{"result" => _}} = BurpeeTrainer.Mcp.handle(scope, request)
    assert Icons.get(:chatgpt) == {:ok, %{mime: "image/png", data: @png}}
  end
end
