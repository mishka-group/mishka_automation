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
end
