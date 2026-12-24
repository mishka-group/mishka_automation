# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Machines.Hello do
  @moduledoc """
  What a runner says of its machine when it pairs and at every call of its door: its `version`, the
  `agents` it found and the `boxes` it can start, and the `sessions` it has open (`task` and
  `attempt`), and with `checks` the rounds of checks it runs. It comes from outside, so a key nobody named is refused and every list has a size.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :version, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=40, regex=^[0-9A-Za-z.+-]+$)"

    field :agents, list(String.t()),
      default: [],
      derives: "validate(list, max_len=20, each=[string, not_empty, max_len=80])"

    field :boxes, list(String.t()),
      default: [],
      derives: "validate(list, max_len=20, each=[string, not_empty, max_len=80])"

    sub_field :sessions, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=32)" do
      field :task, String.t(), enforce: true, derives: "validate(uuid)"
      field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    end

    sub_field :checks, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=32)" do
      field :task, String.t(), enforce: true, derives: "validate(uuid)"
      field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
      field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    end
  end
end
