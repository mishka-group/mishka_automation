# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.RunInputTest do
  @moduledoc "The Run now form's input: the workflow's names, and the values added by hand (#56)."
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.FieldTypes.RunInput

  @assigns %{
    __changed__: nil,
    id: "run_input",
    name: "form[input]",
    value: %{},
    state: %{},
    disabled: false,
    phx_debounce: nil,
    module: nil
  }

  defp drawn(assigns) do
    assigns
    |> RunInput.render(%{options: [%{name: "url"}]})
    |> Phoenix.HTML.Safe.to_iodata()
    |> IO.iodata_to_binary()
    |> LazyHTML.from_fragment()
  end

  test "a record is shown field by field, its JSON behind a press and sent as it is" do
    json = ~s({"title":"A post","tags":["a","b"],"excerpt":null})
    page = drawn(%{@assigns | value: %{"url" => json}})

    fields = page |> LazyHTML.query("[data-role=fields]") |> LazyHTML.text() |> String.split()
    assert fields == ~w(excerpt nothing tags ["a","b"] title A post)

    box = LazyHTML.query(page, "textarea.hidden[name='form[input][url]']")
    assert LazyHTML.text(box) == json
    assert page |> LazyHTML.query("[data-role=show-json]") |> Enum.count() == 1

    # While it is typed and is no JSON yet, the box stays.
    half = drawn(%{@assigns | value: %{"url" => ~s({"title":)}})
    assert Enum.count(LazyHTML.query(half, "textarea:not(.hidden)[name='form[input][url]']")) == 1
    assert Enum.empty?(LazyHTML.query(half, "[data-role=fields]"))
  end

  test "a value a refused save holds as an object is drawn as the JSON it was typed as" do
    page = drawn(%{@assigns | value: %{"url" => %{"title" => "A post"}}})
    assert page |> LazyHTML.query("textarea") |> LazyHTML.text() == ~s({"title":"A post"})
  end

  test "a blank value is left out, and an added row joins the input by its name" do
    params = %{
      "url" => "https://example.com",
      "topic" => " ",
      "__extra" => %{
        "0" => %{"name" => " lang ", "value" => "en"},
        "1" => %{"name" => "", "value" => "lost"},
        "2" => %{"name" => "empty", "value" => ""}
      }
    }

    assert RunInput.parse_params(params, %{}) == %{"url" => "https://example.com", "lang" => "en"}
  end

  test "a long text is a box of lines, and a name that takes a file is picked beside the rows" do
    rows = [
      %{name: "said", placeholder: "Paste it.", kind: :lines},
      %{name: "lang", placeholder: "en"},
      %{name: "file", placeholder: "value", kind: :file}
    ]

    state = %{defaults: %{input_rows: rows}}
    assert RunInput.file?(state)
    refute RunInput.file?(%{defaults: %{input_rows: Enum.take(rows, 2)}})

    assert Enum.map(RunInput.rows(state), &{&1[:name], &1[:type]}) == [
             {"said", :textarea},
             {"lang", :text}
           ]
  end

  test "an added row is the browser's own, so a change sent while typing keeps its name and value" do
    assigns = @assigns

    rows = assigns |> drawn() |> LazyHTML.query(~s([data-role="extra-row"]))

    assert Enum.count(rows) == 5

    for {row, index} <- Enum.with_index(rows) do
      assert LazyHTML.attribute(row, "phx-update") == ["ignore"]
      assert LazyHTML.attribute(row, "id") == ["run_input-extra-#{index}"]
    end
  end
end
