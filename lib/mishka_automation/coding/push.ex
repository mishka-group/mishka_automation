# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Push do
  @moduledoc """
  What a site has a machine push (#24, ADR 0077): the signed `work` of the order `push`
  (`MishkaAutomation.Coding.Order`). It names no login: git on the machine has its own.

  | Field | What it is |
  |---|---|
  | `machine` | who pushes |
  | `task`, `attempt`, `round` | the round whose checks passed |
  | `repository`, `base`, `branch` | the address, the commit the work started from, and the branch the site named |
  | `patch` | `sha256` and `bytes` of what was handed in, which the runner's door hands out |
  | `tree` | the hash of the tree the checks passed on, which the runner compares before it pushes |
  | `box`, `minutes` | the sandbox of the work and how long all of it may take |
  | `number`, `ends` | used once, and unix seconds after which it may not be started |

  The runner pushes only to a repository the owner of the machine named in its settings, and only to a branch
  that is not there yet.
  """

  use GuardedStruct

  @derive JSON.Encoder
  guardedstruct authorized_fields: true do
    field :kind, String.t(), default: "push", derives: "validate(equal=String::push)"
    field :machine, String.t(), enforce: true, derives: "validate(uuid)"
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"

    field :repository, String.t(),
      enforce: true,
      derives: "validate(string, max_len=500, regex=^https://[^\\s@]+$)"

    field :base, String.t(),
      enforce: true,
      derives: "validate(regex=^([0-9a-f]{40}|[0-9a-f]{64})$)"

    field :branch, String.t(),
      enforce: true,
      derives: "validate(string, max_len=200, regex=^auto/[a-z0-9][a-z0-9-]*$)"

    field :patch, map(), enforce: true, derives: "validate(map)"

    field :tree, String.t(),
      enforce: true,
      derives: "validate(regex=^([0-9a-f]{40}|[0-9a-f]{64})$)"

    field :box, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"
    field :minutes, pos_integer(), default: 10, derives: "validate(integer, min_len=1)"
    field :number, String.t(), enforce: true, derives: "validate(string, min_len=16, max_len=100)"
    field :ends, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
  end
end
