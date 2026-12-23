defmodule BurpeeTrainerWeb.HomeWorkoutComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias BurpeeTrainer.WeekWindow
  alias BurpeeTrainerWeb.HomeWorkoutComponents

  test "the week says each day in words: trained, planned or neither, and which is today" do
    monday = ~D[2026-12-21]
    wednesday = Date.add(monday, 2)
    days = WeekWindow.days(monday, [monday], [{wednesday, 1_200}, {Date.add(monday, 6), 2_400}])

    html =
      render_component(&HomeWorkoutComponents.week_progress/1,
        slot: %{slot_date: wednesday, completed_sec: 1_200, weekly_target_sec: 4_800},
        days: days
      )
      |> LazyHTML.from_fragment()

    said = html |> LazyHTML.query("li .sr-only") |> Enum.map(&LazyHTML.text/1)

    assert ["Monday, trained", "Tuesday, nothing planned", "Wednesday, 20 minutes planned" | _] =
             said

    assert List.last(said) == "Sunday, 40 minutes planned"

    today = html |> LazyHTML.query("[aria-current=date]") |> LazyHTML.text()
    assert today =~ "Wednesday"
  end
end
