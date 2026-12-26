# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Helpers.JobLogTest do
  @moduledoc """
  The line of a failed background job names the resource, the row, the action and the errors, and
  holds none of their text; another module's line is passed on as it is.
  A real job that fails is in `MishkaAutomation.AlertDeliverTest`.
  """
  use ExUnit.Case, async: true

  alias MishkaAutomation.Helpers.JobLog

  test "each error is named once, and a line without one or of another module stays" do
    modules = %{Worker => true}
    line = &%{level: :error, msg: {:string, &1}, meta: %{mfa: {&2, :handle_error, 4}}}

    text =
      "Error for a row!\n\n** (Ash.Error.Unknown) Ada owes 12\n* ** (KeyError) key :ada\n** (KeyError) b"

    assert %{msg: {:string, "Error for a row! Ash.Error.Unknown, KeyError"}} =
             JobLog.log_filter(line.(text, Worker), modules)

    for event <- [
          line.(text, Other),
          line.("Nothing failed.", Worker),
          %{level: :error, msg: {:report, %{}}, meta: %{}}
        ],
        do: assert(JobLog.log_filter(event, modules) == event)
  end
end
