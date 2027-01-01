# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.UIAdapterTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Design.Icons
  alias MishkaAutomationWeb.UIAdapter

  defp paths(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.query("path") |> LazyHTML.attribute("d")

  test "a design icon name is drawn with the design's path" do
    assert paths(render_component(&UIAdapter.icon/1, name: "bolt")) == [Icons.path("bolt")]
  end

  test "a heroicon name still goes to the stock piece" do
    html = render_component(&UIAdapter.icon/1, name: "hero-x-mark")
    assert html =~ "hero-x-mark"
  end

  test "a button with a design icon keeps its label, its click and the design's icon" do
    html =
      render_component(&UIAdapter.button/1,
        icon: "play",
        label: "Run it",
        rest: %{"phx-click": "run"}
      )

    doc = LazyHTML.from_fragment(html)
    assert LazyHTML.attribute(LazyHTML.query(doc, "button"), "phx-click") == ["run"]
    assert paths(html) == [Icons.path("play")]
    assert LazyHTML.text(LazyHTML.query(doc, ".lbl")) == "Run it"
  end

  test "a window draws its design icon in its head, and keeps the stock ids a page opens it by" do
    html =
      render_component(&UIAdapter.window/1,
        id: "new-thing",
        icon: "flow",
        title: "New thing",
        inner_block: []
      )

    doc = LazyHTML.from_fragment(html)

    assert paths(LazyHTML.to_html(LazyHTML.query(doc, "[data-role=gervaz-panel-tile]"))) == [
             Icons.path("flow")
           ]

    for id <- ~w(new-thing-panel new-thing-body new-thing-close new-thing-title) do
      assert LazyHTML.query(doc, "#" <> id) |> Enum.count() == 1
    end
  end

  test "on a phone a window fills the screen, square, its footer under a scrolling body" do
    html =
      render_component(&UIAdapter.window/1,
        id: "new-thing",
        title: "New thing",
        inner_block: [],
        footer: [%{inner_block: fn _changed, _arg -> "Save" end}]
      )

    panel = html |> LazyHTML.from_fragment() |> LazyHTML.query("#new-thing-panel")
    classes = panel |> LazyHTML.attribute("class") |> hd() |> String.split()

    for class <- ~w(max-sm:inset-0 max-sm:h-dvh max-sm:w-full sm:rounded-[20px]),
        do: assert(class in classes, class)

    refute "rounded-[20px]" in classes
    refute "max-sm:h-fit" in classes
  end

  test "a toggle with a label is one card that holds its switch, its label and its note" do
    html =
      render_component(&UIAdapter.toggle_input/1,
        name: "form[sandbox]",
        id: "sandbox",
        label: "Run it in the sandbox",
        note: "Nothing is sent.",
        checked: true
      )

    doc = LazyHTML.from_fragment(html)
    card = LazyHTML.query(doc, "label:has([role=switch])")

    assert LazyHTML.text(card) =~ "Run it in the sandbox"
    assert LazyHTML.text(card) =~ "Nothing is sent."
    assert LazyHTML.attribute(LazyHTML.query(card, "[role=switch]"), "checked") == [""]
  end

  test "a toggle that is switched off for the reader sends no value of its own" do
    for {disabled, sends} <- [{true, 0}, {false, 1}] do
      doc =
        (&UIAdapter.toggle_input/1)
        |> render_component(
          name: "form[prompt]",
          label: "Always",
          checked: true,
          disabled: disabled
        )
        |> LazyHTML.from_fragment()

      assert doc |> LazyHTML.query("input[type=hidden]:not([disabled])") |> Enum.count() == sends
    end
  end

  test "a neutral notice is a plain info box, not an alert" do
    html = render_component(&UIAdapter.alert/1, type: :neutral, content: "You get a canvas.")
    doc = LazyHTML.from_fragment(html)

    assert LazyHTML.text(LazyHTML.query(doc, "[data-role=automation-info]")) =~
             "You get a canvas."

    assert Enum.empty?(LazyHTML.query(doc, "[role=alert]"))
  end

  test "a box of a pick of many is a chip, and a single checkbox stays the stock one" do
    chip =
      render_component(&UIAdapter.checkbox/1,
        name: "form[answered_by][]",
        value: "u1",
        label: "Lena",
        checked: true,
        hidden_input: false
      )

    assert LazyHTML.text(LazyHTML.from_fragment(chip)) =~ "✓"

    single =
      render_component(&UIAdapter.checkbox/1,
        name: "form[agree]",
        value: "true",
        label: "Agree",
        hidden_input: true
      )

    refute single =~ "✓"
  end

  test "a closed choice of the level cards cannot be picked" do
    html =
      render_component(&UIAdapter.segmented_control/1,
        name: "form[level]",
        id: "level",
        value: "1",
        options: [
          %{label: "Level 1", value: "1", description: "Asks before every step", disabled: false},
          %{
            label: "Level 3",
            value: "3",
            description: "Today as level 2\nOpens after 30 runs",
            disabled: true
          }
        ],
        extra: %{help: fn -> %{title: "What is a good run?", text: "One with no warning."} end}
      )

    doc = LazyHTML.from_fragment(html)
    assert LazyHTML.attribute(LazyHTML.query(doc, "input[disabled]"), "value") == ["3"]
    assert LazyHTML.attribute(LazyHTML.query(doc, "input[checked]"), "value") == ["1"]

    # Why it is closed is part of the card, so a screen reader says it with its name.
    assert LazyHTML.text(LazyHTML.query(doc, "label[data-value='3'] span > span:nth-child(2)")) =~
             "Opens after 30 runs"

    # The help is a native disclosure: a press or a key opens it.
    assert LazyHTML.text(LazyHTML.query(doc, "details > summary")) =~ "What is a good run?"
    assert LazyHTML.text(LazyHTML.query(doc, "details > p")) == "One with no warning."

    [grid_class] =
      LazyHTML.attribute(LazyHTML.query(doc, "[data-role=gervaz-segmented-control]"), "class")

    assert grid_class =~ "grid-cols-2"
    assert grid_class =~ "@xl:grid-flow-col"
    refute grid_class =~ "sm:grid-flow-col"

    assert LazyHTML.query(doc, ".\\@container > [data-role=gervaz-segmented-control]")
           |> Enum.count() == 1
  end

  test "an empty table draws its design icon; a heroicon still goes to the stock piece" do
    html =
      render_component(&UIAdapter.empty_state/1, message: "No connection matches", icon: "key")

    assert paths(html) == [Icons.path("key")]
    assert html =~ "No connection matches"

    assert render_component(&UIAdapter.empty_state/1, message: "None", icon: "hero-inbox") =~
             "hero-inbox"
  end

  test "a Lua code box takes the completions its form's defaults read once, else reads its place's" do
    read = [%{label: "only.this", type: "function"}]

    given =
      render_component(&UIAdapter.textarea/1,
        id: "code",
        name: "form[code]",
        value: "return 1",
        extra: %{code: "lua", completions: :script},
        state: %{defaults: %{completions: %{script: read}}}
      )

    assert labels(given) == ["only.this"]

    asked =
      render_component(&UIAdapter.textarea/1,
        id: "join",
        name: "form[expression]",
        value: "ok > 1",
        extra: %{code: "lua", completions: :expression},
        state: %{defaults: %{completions: %{script: read}}}
      )

    assert labels(asked) == ~w(total needed ok refused failed open)
  end

  defp labels(html) do
    [json] =
      html
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-language=lua]")
      |> LazyHTML.attribute("data-completions")

    json |> Jason.decode!() |> Enum.map(& &1["label"])
  end

  test "every other piece is the stock one" do
    html = render_component(&UIAdapter.empty_state/1, message: "No workflow matches")
    assert html =~ "No workflow matches"
  end
end
