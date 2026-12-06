# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.RunsFilter do
  @moduledoc "The test extension's filter of the Runs list: the runs whose label is the one picked."

  require Ash.Query

  def call(%{query: query, values: %{"test.channel" => label}} = data),
    do: {:reply, %{data | query: Ash.Query.filter(query, started_by_label == ^label)}}

  def call(data), do: {:reply, data}
end
