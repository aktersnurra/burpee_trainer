defmodule BurpeeTrainer.Coach.ProviderTest do
  use ExUnit.Case, async: true

  alias BurpeeTrainer.Coach.Provider

  test "an MCP client is known by its name, whatever its case; an unknown one is no coach" do
    assert Provider.from_client_name("claude-ai") == {:ok, :claude}
    assert Provider.from_client_name("Anthropic/ClaudeAI") == {:ok, :claude}
    assert Provider.from_client_name("ChatGPT") == {:ok, :chatgpt}
    assert Provider.from_client_name("openai-mcp") == {:ok, :chatgpt}
    assert Provider.from_client_name("curl") == :error
    assert Provider.from_client_name(nil) == :error
  end

  test "a coach's link opens its own app on a new chat with the prompt typed" do
    for provider <- Provider.all() do
      uri = URI.parse(Provider.chat_url(provider, "Plan today & tomorrow"))
      assert uri.scheme == "https"
      assert URI.decode_query(uri.query) == %{"q" => "Plan today & tomorrow"}
    end

    assert URI.parse(Provider.chat_url(:claude, "x")).host == "claude.ai"
    assert URI.parse(Provider.chat_url(:chatgpt, "x")).host == "chatgpt.com"
  end
end
