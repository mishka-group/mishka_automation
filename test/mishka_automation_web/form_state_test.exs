# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FormStateTest do
  @moduledoc "What a form holds for a field: typed, emptied, not sent, or not built yet."
  use ExUnit.Case, async: true

  alias MishkaAutomationWeb.FormState

  defp state(params, opened),
    do: %{form: Phoenix.Component.to_form(params, as: :form), field_values: opened}

  test "what was typed stands before what the form opened with" do
    assert FormState.value(state(%{"who" => "api"}, %{who: "server"}), :who, "") == "api"
  end

  test "a field sent empty is empty, never what the form opened with" do
    for empty <- ["", nil] do
      emptied = state(%{"who" => empty}, %{who: "server"})
      assert FormState.value(emptied, :who, "") == ""
      assert FormState.value(emptied, :who, "group") == "group"
      assert FormState.value(emptied, :who, nil) == ""
    end
  end

  test "a field not sent holds what the form opened with, a picker's pick among them" do
    assert FormState.value(state(%{}, %{who: "server"}), :who, "") == "server"
    assert FormState.value(state(%{"other" => "x"}, %{who: "server"}), :who, "") == "server"
    assert FormState.value(state(%{}, %{}), :who, "group") == "group"
  end

  test "a form not built yet holds what it opens with" do
    assert FormState.value(%{form: nil, field_values: %{who: "server"}}, :who, "") == "server"
    assert FormState.value(%{form: nil}, :who, "group") == "group"
  end
end
