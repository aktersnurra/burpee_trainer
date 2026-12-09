defmodule BurpeeTrainerWeb.HomeCoachChoiceTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts
  alias BurpeeTrainer.Accounts.Scope

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = Accounts.update_timezone(user, "Etc/UTC")
    {:ok, conn: init_test_session(conn, %{user_id: user.id}), scope: Scope.for_user(user)}
  end

  test "with one coach Home links to it and offers no choice", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/")
    assert has_element?(view, ~s|#home-ask-plan[href^="https://claude.ai/new?"]|)
    refute has_element?(view, "#home-ask-plan-coaches")
  end

  test "with two coaches the owner changes the default from the menu, and it is remembered",
       %{conn: conn, scope: scope} do
    :ok = Accounts.note_coach(scope, :chatgpt)
    {:ok, view, _} = live(conn, ~p"/")

    assert has_element?(view, ~s|#home-ask-plan[href^="https://claude.ai/new?"]|)

    assert has_element?(
             view,
             ~s|#home-ask-plan-coaches[aria-haspopup=menu][aria-label="Change coach"]|
           )

    assert has_element?(
             view,
             ~s|#home-ask-plan-menu [role=menuitemradio][aria-checked=true]|,
             "Claude"
           )

    view |> element(~s|#home-ask-plan-menu [phx-value-coach=chatgpt]|) |> render_click()

    assert has_element?(view, ~s|#home-ask-plan[href^="https://chatgpt.com/?"]|)

    assert has_element?(
             view,
             ~s|#home-ask-plan-menu [role=menuitemradio][aria-checked=true]|,
             "ChatGPT"
           )

    assert Accounts.coaches(scope) == [:chatgpt, :claude]
  end

  test "a forged coach changes nothing", %{conn: conn, scope: scope} do
    {:ok, view, _} = live(conn, ~p"/")
    render_click(view, "set_coach", %{"coach" => "chatgpt"})
    render_click(view, "set_coach", %{"coach" => "nobody"})
    assert Accounts.coaches(scope) == [:claude]
  end
end
