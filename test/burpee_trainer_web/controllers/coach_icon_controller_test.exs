defmodule BurpeeTrainerWeb.CoachIconControllerTest do
  use BurpeeTrainerWeb.ConnCase, async: false

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Coach.Icons

  @png <<137, 80, 78, 71, 13, 10, 26, 10, 1>>

  setup %{conn: conn} do
    {:ok, conn: init_test_session(conn, %{user_id: user_fixture().id})}
  end

  test "a coach's stored icon is served as the image it is", %{conn: conn} do
    :ok = Icons.put(:chatgpt, %{mime: "image/png", data: @png})
    conn = get(conn, ~p"/coach-icons/chatgpt")
    assert response(conn, 200) == @png
    assert get_resp_header(conn, "content-type") == ["image/png"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
  end

  test "a coach with no icon yet gets the plain mark; an unknown coach is not found", %{
    conn: conn
  } do
    conn = get(conn, ~p"/coach-icons/chatgpt")
    assert response(conn, 200) =~ "<svg"
    assert get_resp_header(conn, "cache-control") == ["no-store"]

    assert conn |> recycle() |> get("/coach-icons/nobody") |> response(404)
  end
end
