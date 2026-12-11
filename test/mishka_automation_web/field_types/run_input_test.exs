# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.RunInputTest do
  @moduledoc "The Run now form's input: the workflow's names, and the values added by hand (#56)."
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.FieldTypes.RunInput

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

  test "an added row is the browser's own, so a change sent while typing keeps its name and value" do
    assigns = %{
      __changed__: nil,
      id: "run_input",
      name: "form[input]",
      value: %{},
      state: %{},
      disabled: false,
      phx_debounce: nil,
      module: nil
    }

    rows =
      assigns
      |> RunInput.render(%{options: [%{name: "url"}]})
      |> Phoenix.HTML.Safe.to_iodata()
      |> IO.iodata_to_binary()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(~s([data-role="extra-row"]))

    assert Enum.count(rows) == 5

    for {row, index} <- Enum.with_index(rows) do
      assert LazyHTML.attribute(row, "phx-update") == ["ignore"]
      assert LazyHTML.attribute(row, "id") == ["run_input-extra-#{index}"]
    end
  end
end
