defmodule BurpeeTrainer.Mcp.WeekCardTest do
  use BurpeeTrainer.DataCase, async: false
  use ExUnitProperties

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Mcp
  alias BurpeeTrainer.Mcp.WeekCard

  @monday ~D[2026-12-07]

  defp rpc(scope, method, params) do
    {:reply, %{"result" => result}} =
      Mcp.handle(scope, %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params})

    result
  end

  defp entry(offset),
    do: %{
      date: Date.add(@monday, offset),
      burpee_type: Enum.at([:six_count, :navy_seal], rem(offset, 2)),
      duration_sec: 1200
    }

  property "the week's row is what was done, then what is queued for the rest of the week, by day" do
    check all(
            today_offset <- integer(0..6),
            done <- list_of(integer(0..6), max_length: 5),
            planned <- list_of(integer(0..13), max_length: 6)
          ) do
      done = done |> Enum.filter(&(&1 <= today_offset)) |> Enum.sort() |> Enum.map(&entry/1)

      planned =
        planned
        |> Enum.filter(&(&1 >= today_offset))
        |> Enum.with_index(1)
        |> Enum.map(fn {offset, id} -> Map.put(entry(offset), :id, id) end)

      card =
        WeekCard.build(%{
          week_start: @monday,
          today: Date.add(@monday, today_offset),
          target_sec: 4800,
          completed_sec: 1200 * length(done),
          streak_weeks: 0,
          done: done,
          planned: planned,
          next: nil
        })

      {were_done, queued} = Enum.split_with(card["sessions"], &(&1["status"] == "done"))
      assert card["sessions"] == were_done ++ queued
      assert length(were_done) == length(done)

      # Next week's workouts are not this week's.
      in_week = Enum.filter(planned, &(Date.diff(&1.date, @monday) <= 6))
      assert Enum.sort(Enum.map(queued, & &1["id"])) == Enum.sort(Enum.map(in_week, & &1.id))
      assert Enum.map(queued, & &1["date"]) == Enum.sort(Enum.map(queued, & &1["date"]))
    end
  end

  describe "through the server" do
    setup do
      user = user_fixture()
      {:ok, user: user, scope: Scope.for_user(user)}
    end

    test "show_week returns the week the card shows and names the card", %{
      user: user,
      scope: scope
    } do
      item = queue_fixture(user)

      free_form_session_fixture(user, %{
        "duration_sec_actual" => 1200,
        "burpee_count_actual" => 38
      })

      result = rpc(scope, "tools/call", %{"name" => "show_week", "arguments" => %{}})
      refute result["isError"]
      card = result["structuredContent"]

      assert %{"minutes_done" => 20, "minutes_target" => target, "today" => today} = card["week"]
      assert target > 0

      assert [
               %{"status" => "done", "burpee_type" => "six_count", "minutes" => 20},
               %{"status" => "queued", "date" => ^today, "minutes" => 20, "id" => id}
             ] = card["sessions"]

      assert id == item.id

      # The graph is the next queued workout's: the same data its own card has.
      assert %{"item" => %{"id" => ^id}, "workout" => %{"reps" => _}, "path" => %{"points" => _}} =
               card["next"]

      show = Enum.find(rpc(scope, "tools/list", %{})["tools"], &(&1["name"] == "show_week"))
      uri = show["_meta"]["ui"]["resourceUri"]
      assert uri == "ui://burpee/week-card"

      assert %{"contents" => [%{"mimeType" => "text/html;profile=mcp-app", "text" => html}]} =
               rpc(scope, "resources/read", %{"uri" => uri})

      assert html =~ "<!doctype html>"
      assert Enum.any?(rpc(scope, "resources/list", %{})["resources"], &(&1["uri"] == uri))
    end

    test "a week with nothing done or queued has no rows and no graph, and another user's week stays theirs",
         %{scope: scope} do
      theirs = user_fixture()
      queue_fixture(theirs)
      free_form_session_fixture(theirs, %{"duration_sec_actual" => 1200})

      card =
        rpc(scope, "tools/call", %{"name" => "show_week", "arguments" => %{}})[
          "structuredContent"
        ]

      assert %{"minutes_done" => 0} = card["week"]
      assert card["sessions"] == []
      assert card["next"] == nil
    end
  end
end
