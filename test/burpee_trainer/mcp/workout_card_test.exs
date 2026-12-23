defmodule BurpeeTrainer.Mcp.WorkoutCardTest do
  use BurpeeTrainer.DataCase, async: false
  use ExUnitProperties

  import BurpeeTrainer.Fixtures

  alias BurpeeTrainer.Accounts.Scope
  alias BurpeeTrainer.Mcp
  alias BurpeeTrainer.Mcp.WorkoutCard
  alias BurpeeTrainer.Queue.Item

  @day ~D[2026-12-08]

  defp rpc(scope, method, params) do
    {:reply, %{"result" => result}} =
      Mcp.handle(scope, %{"jsonrpc" => "2.0", "id" => 1, "method" => method, "params" => params})

    result
  end

  defp call(scope, name, arguments) do
    result = rpc(scope, "tools/call", %{"name" => name, "arguments" => arguments})

    if result["isError"],
      do: {:error, hd(result["content"])["text"]},
      else: {:ok, result["structuredContent"]}
  end

  defp definition(set_reps) do
    events =
      set_reps
      |> Enum.map(
        &%{"kind" => "work", "reps" => &1, "sec_per_rep" => 5.4, "sec_per_burpee" => 4.0}
      )
      |> Enum.intersperse(%{"kind" => "rest", "duration_sec" => 120.4})

    %{"burpee_type" => "six_count", "target_duration_sec" => 1200, "events" => events}
  end

  defp facts(set_reps, sessions) do
    %{
      item: %Item{
        id: 7,
        workout: {:plan, 1},
        scheduled_on: @day,
        source: {:coach, "Claude"},
        reason: "A steady day.",
        review: "The rests may be short.",
        status: :planned
      },
      today: @day,
      week_start: Date.beginning_of_week(@day),
      url: "https://app.test/w/7",
      name: "Starter Six-Count",
      definition: definition(set_reps),
      sessions: sessions,
      since: Date.add(@day, -28),
      goal: nil,
      done_reps: nil,
      start: %{"camera" => false, "warmup" => true}
    }
  end

  property "each set's change from last time adds up to the workout's change" do
    check all(
            set_reps <- list_of(integer(1..12), min_length: 1, max_length: 16),
            before <- list_of(integer(1..12), length: length(set_reps))
          ) do
      session = %{
        date: Date.add(@day, -2),
        reps: Enum.sum(before),
        planned_reps: Enum.sum(before),
        set_reps: before
      }

      %{"workout" => workout, "previous" => previous} =
        WorkoutCard.build(facts(set_reps, [session]))

      changes = Enum.map(workout["sets"], &(&1["reps"] - &1["was"]))
      assert Enum.sum(changes) == workout["reps"] - previous["planned_reps"]
      assert workout["reps"] == Enum.sum(set_reps)
      # The lines cover every set once, so a line's place says which sets it is.
      assert workout["lines"] |> Enum.map(& &1["count"]) |> Enum.sum() == length(set_reps)
    end
  end

  test "sets carry their work and the rest after them; a workout with other sets has no was" do
    session = %{date: Date.add(@day, -2), reps: 9, planned_reps: 10, set_reps: [5, 5]}

    %{"workout" => %{"sets" => sets}, "path" => path} =
      WorkoutCard.build(facts([5, 6, 5], [session, %{session | date: Date.add(@day, -40)}]))

    assert [
             %{"reps" => 5, "work_sec" => 27, "rest_sec" => 120, "was" => nil},
             %{"reps" => 6, "work_sec" => 32, "rest_sec" => 120},
             %{"reps" => 5, "rest_sec" => nil}
           ] = sets

    # Only sessions since the path's start are on it.
    assert path == %{"points" => [%{"date" => "2026-12-06", "reps" => 9}], "goal" => nil}
  end

  describe "through the server" do
    setup do
      user = user_fixture()
      {:ok, user: user, scope: Scope.for_user(user), item: queue_fixture(user)}
    end

    test "show_workout returns what the card shows, with the coach's words, and names the card",
         %{scope: scope, item: item} do
      {:ok, card} =
        call(scope, "show_workout", %{
          "id" => item.id,
          "why" => "Last time you went up by three, the last two sets slipped.",
          "suggestions" => ["Hold at 100", "More rest before set 9"],
          "sets" => [
            %{"set" => 4, "why" => "You held the beat here.", "suggestions" => ["Set 4: 11 reps"]}
          ]
        })

      assert %{"id" => id, "status" => "planned", "url" => url} = card["item"]
      assert id == item.id
      assert url =~ ~r{^https?://.+/w/#{item.id}$}
      assert %{"name" => "Starter Six-Count", "reps" => reps, "sets" => sets} = card["workout"]
      assert reps == sets |> Enum.map(& &1["reps"]) |> Enum.sum()
      assert card["coach"]["suggestions"] == ["Hold at 100", "More rest before set 9"]
      assert [%{"set" => 4, "suggestions" => ["Set 4: 11 reps"]}] = card["coach"]["sets"]

      tools = rpc(scope, "tools/list", %{})["tools"]
      show = Enum.find(tools, &(&1["name"] == "show_workout"))
      assert show["_meta"]["ui"]["resourceUri"] == "ui://burpee/workout-card"
      refresh = Enum.find(tools, &(&1["name"] == "get_workout_card"))
      assert refresh["_meta"]["ui"]["visibility"] == ["app"]

      assert %{"contents" => [%{"mimeType" => "text/html;profile=mcp-app", "text" => html}]} =
               rpc(scope, "resources/read", %{"uri" => show["_meta"]["ui"]["resourceUri"]})

      assert html =~ "<!doctype html>"
    end

    test "words unfit for the athlete, a set that is not there and another user's item show nothing",
         %{scope: scope, item: item} do
      why = "Last time the last two sets slipped."
      theirs = queue_fixture(user_fixture())

      for args <- [
            %{"id" => item.id, "why" => " "},
            %{"id" => item.id, "why" => "Your level_1a is close."},
            %{"id" => item.id, "why" => why, "suggestions" => ["a", "b", "c"]},
            %{"id" => item.id, "why" => why, "suggestions" => ["Raise target_reps"]},
            %{"id" => item.id, "why" => why, "sets" => [%{"set" => 99, "why" => why}]},
            %{"id" => theirs.id, "why" => why}
          ] do
        assert {:error, message} = call(scope, "show_workout", args)
        assert message =~ "nothing was shown"
      end

      assert {:error, _} = call(scope, "get_workout_card", %{"id" => theirs.id})
    end

    test "the card starts as the account last started, unless the athlete told Claude otherwise",
         %{scope: scope, item: item} do
      why = "Last time the last two sets slipped."

      {:ok, card} = call(scope, "show_workout", %{"id" => item.id, "why" => why})
      assert card["start"] == %{"camera" => false, "warmup" => true}

      :ok =
        BurpeeTrainer.Accounts.remember_start_choices(scope, %{
          "camera" => true,
          "warmup" => false
        })

      {:ok, card} = call(scope, "get_workout_card", %{"id" => item.id})
      assert card["start"] == %{"camera" => true, "warmup" => false}

      # What they said in the chat is for this card only; the account keeps its own.
      {:ok, card} =
        call(scope, "show_workout", %{"id" => item.id, "why" => why, "warmup" => true})

      assert card["start"] == %{"camera" => true, "warmup" => true}
      {:ok, card} = call(scope, "get_workout_card", %{"id" => item.id})
      assert card["start"] == %{"camera" => true, "warmup" => false}

      assert {:error, message} =
               call(scope, "show_workout", %{"id" => item.id, "why" => why, "camera" => "on"})

      assert message =~ "nothing was shown"
    end

    test "the card reads what became of its item, and the last session it is compared with",
         %{user: user, scope: scope, item: item} do
      free_form_session_fixture(user, %{
        "burpee_count_actual" => 96,
        "duration_sec_actual" => 1200,
        "completed_at" => DateTime.add(DateTime.utc_now(:second), -3, :day)
      })

      # A warmup and a session of another length are not what this workout is compared with.
      earlier = DateTime.add(DateTime.utc_now(:second), -2, :day)

      free_form_session_fixture(user, %{
        "duration_sec_actual" => 1200,
        "tags" => "warmup",
        "completed_at" => earlier
      })

      free_form_session_fixture(user, %{"duration_sec_actual" => 2400, "completed_at" => earlier})

      {:ok, card} = call(scope, "get_workout_card", %{"id" => item.id})

      assert card["item"]["status"] == "planned"
      assert %{"reps" => 96} = card["previous"]
      assert [%{"reps" => 96}] = card["path"]["points"]
      refute Map.has_key?(card, "coach")

      {:ok, _} = call(scope, "skip_queue_item", %{"id" => item.id})
      {:ok, card} = call(scope, "get_workout_card", %{"id" => item.id})
      assert card["item"]["status"] == "skipped"
    end
  end
end
