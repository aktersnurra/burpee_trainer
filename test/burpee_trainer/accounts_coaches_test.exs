defmodule BurpeeTrainer.AccountsCoachesTest do
  use BurpeeTrainer.DataCase, async: false

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts
  alias BurpeeTrainer.Accounts.Scope

  setup do
    {:ok, scope: Scope.for_user(user_fixture())}
  end

  test "with no coach connected yet the account's coach is Claude", %{scope: scope} do
    assert Accounts.coaches(scope) == [:claude]
  end

  test "a second coach that connects is offered and does not become the default", %{scope: scope} do
    :ok = Accounts.note_coach(scope, :chatgpt)
    :ok = Accounts.note_coach(scope, :chatgpt)
    :ok = Accounts.note_coach(scope, :claude)
    assert Accounts.coaches(scope) == [:claude, :chatgpt]
  end

  test "the owner makes a connected coach the default; one that never connected is refused",
       %{scope: scope} do
    assert Accounts.set_default_coach(scope, :chatgpt) == {:error, :not_connected}
    :ok = Accounts.note_coach(scope, :chatgpt)
    assert Accounts.set_default_coach(scope, :chatgpt) == :ok
    assert Accounts.coaches(scope) == [:chatgpt, :claude]
  end

  test "a coach is one account's own", %{scope: scope} do
    other = Scope.for_user(user_fixture())
    :ok = Accounts.note_coach(other, :chatgpt)
    assert Accounts.coaches(scope) == [:claude]
  end

  test "the MCP server notes the assistant that connects", %{scope: scope} do
    request = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => "initialize",
      "params" => %{"protocolVersion" => "2025-06-18", "clientInfo" => %{"name" => "ChatGPT"}}
    }

    assert {:reply, %{"result" => _}} = BurpeeTrainer.Mcp.handle(scope, request)
    assert Accounts.coaches(scope) == [:claude, :chatgpt]

    unknown = put_in(request, ["params", "clientInfo", "name"], "curl")
    assert {:reply, %{"result" => _}} = BurpeeTrainer.Mcp.handle(scope, unknown)
    assert Accounts.coaches(scope) == [:claude, :chatgpt]
  end
end
