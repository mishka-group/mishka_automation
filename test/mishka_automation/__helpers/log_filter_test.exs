# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.LogFilterTest do
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.LogFilter

  test "a filter is added once, and again after it was dropped" do
    filter = {fn event, _config -> event end, nil}
    on_exit(fn -> :logger.remove_primary_filter(__MODULE__) end)

    assert :ok = LogFilter.ensure(__MODULE__, filter)
    assert :ok = LogFilter.ensure(__MODULE__, filter)
    assert [_one] = in_place()

    :ok = :logger.remove_primary_filter(__MODULE__)
    assert :ok = LogFilter.ensure(__MODULE__, filter)
    assert [_one] = in_place()
  end

  defp in_place,
    do: Enum.filter(:logger.get_primary_config().filters, &match?({__MODULE__, _filter}, &1))
end
