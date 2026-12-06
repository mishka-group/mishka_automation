# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.ExportColumns do
  @moduledoc "A test extension's column group of the runs file: the run's label."

  def call(%{groups: groups} = data) do
    group = %{
      key: "test.label",
      label: "Label",
      columns: ["label"],
      values: {__MODULE__, :values}
    }

    {:reply, %{data | groups: groups ++ [group]}}
  end

  def values(run), do: [run.started_by_label]
end
