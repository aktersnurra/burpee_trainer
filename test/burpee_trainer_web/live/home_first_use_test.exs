defmodule BurpeeTrainerWeb.HomeFirstUseTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import BurpeeTrainer.Fixtures

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, user} = BurpeeTrainer.Accounts.update_timezone(user, "Etc/UTC")
    {:ok, conn: init_test_session(conn, %{user_id: user.id}), user: user}
  end

  test "a fresh user is asked to plan the week, and the workouts are one tap away",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(
             view,
             "[data-home-state=unplanned] ~ #nav-bar [data-primary-action=choose]"
           )

    refute has_element?(view, "#home-action")

    view |> element("#home-choose") |> render_click()

    assert has_element?(
             view,
             "#home-alternatives-panel:not([hidden]) #home-alternatives",
             "Starter Six-Count"
           )
  end
end
