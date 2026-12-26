# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.OneEmptyChoiceTest do
  @moduledoc """
  A select of a form has one empty choice at most: mishka_gervaz adds its "Select..." unless the field says a
  `default`, so a field whose own options hold an empty one ("Any source") says `default ""`.
  """

  # Some options are read from the installed plugins and the site's settings.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaGervaz.Form.Types.Field.Select
  alias MishkaGervaz.ResourceInfo

  test "no select of a form draws gervaz's empty choice beside one of its own" do
    {:ok, modules} = :application.get_key(:mishka_automation, :modules)

    selects =
      for module <- modules,
          Code.ensure_loaded?(module),
          function_exported?(module, :spark_is, 0),
          %{type: type} = field <- fields(module),
          type in [:select, Select],
          field[:mode] != :search,
          do: {module, field}

    assert length(selects) > 50

    twice =
      for {module, field} <- selects,
          Select.prompt(field) != nil,
          Enum.any?(options(field[:options]), &match?({_label, ""}, &1)),
          do: {module, field.name}

    assert twice == []
  end

  defp fields(module) do
    ResourceInfo.form_fields(module)
  rescue
    _no_form -> []
  end

  # Options that need more of the page than its site are held by the page's own test.
  defp options(options) when is_list(options), do: options
  defp options(options) when is_function(options, 0), do: options.()

  defp options(options) when is_function(options, 1) do
    options.(%{defaults: %{}, form: nil, field_values: %{}, site: "global", current_user: nil})
  rescue
    _needs_the_page -> []
  end

  defp options(_none), do: []
end
