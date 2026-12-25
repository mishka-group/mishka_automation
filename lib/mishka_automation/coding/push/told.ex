# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Push.Told do
  @moduledoc """
  What a machine says when it could not push (`MishkaAutomation.Coding.Push`): `why`, in one sentence. That it
  pushed it says by naming the order as done, and the site believes the code host, not the machine.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :kind, String.t(), enforce: true, derives: "validate(equal=String::push)"
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :ended, String.t(), enforce: true, derives: "validate(equal=String::failed)"
    field :why, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=2000)"
  end
end
