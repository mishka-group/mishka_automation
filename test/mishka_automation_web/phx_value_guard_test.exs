# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.PhxValueGuardTest do
  @moduledoc """
  No press sends its pick as `phx-value-value`. LiveView's JavaScript copies the `phx-value-*`
  attributes and then writes the element's own `value` over `value`: a `<button>` with no `value`
  attribute sends `""`, so the press does nothing in a browser. `Phoenix.LiveViewTest` does not run
  that JavaScript, so a page test passes either way; this check reads the source instead. A press
  names its pick after what it is (`phx-value-section`, `phx-value-filter`), and a component that
  builds `phx-value-<param>` never defaults `param` to `"value"`.
  """
  use ExUnit.Case, async: true

  @written ~r/phx-value-value(?![\w-])/
  @defaulted ~r/attr\(:param,[^)]*default: "value"/

  test "no element in lib sends a phx-value-value" do
    assert found(@written) == [],
           "LiveView overwrites phx-value-value with the element's own value; name it after the pick:\n" <>
             Enum.join(found(@written), "\n")
  end

  test "no component defaults the name of its pushed pick to value" do
    assert found(@defaulted) == [],
           "a phx-value-<param> component must not default param to \"value\":\n" <>
             Enum.join(found(@defaulted), "\n")
  end

  defp found(pattern) do
    for file <- Path.wildcard("lib/**/*.{ex,heex}"),
        {line, number} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
        Regex.match?(pattern, line),
        do: "#{file}:#{number}"
  end
end
