# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Round do
  @moduledoc "Which round a server runner asks the bytes of, as it comes from outside."

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
  end
end
