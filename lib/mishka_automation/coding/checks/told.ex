# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Checks.Told do
  @moduledoc """
  What the check place tells the site of one round (#24): everything it knows so far, so one that is
  sent again changes nothing. `builder/1` is the only way in: a key nobody named is refused, and
  every text and list has a size.

  All of its texts were printed by code a stranger wrote. They are read as text, never as an order
  or a page.

  | Field | What it is |
  |---|---|
  | `task`, `attempt`, `round` | as the work named them (`MishkaAutomation.Coding.Checks.Work`) |
  | `tree`, `commits` | the hash of the tree that was checked, and how many commits made it |
  | `checks` | `key`, `at` (`first` or `head`), `state` (`passed`, `failed`, `no_result`), `seconds`, `why` and the last `lines` |
  | `ended` | `done`, `no_result` or `stopped`; nothing while it works |
  | `why` | one sentence on how it ended |
  | `fits` | `false` when the commits do not fit the one they start from |
  | `refused` | the hosts it wanted that are not on the list, `host` and `times` |

  `test/fixtures/coding/checked.json` is one both sides are tested against.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :round, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"

    field :tree, String.t(), derives: "validate(optional=[regex=^([0-9a-f]{40}|[0-9a-f]{64})$])"

    field :commits, non_neg_integer(), derives: "validate(optional=[integer, min_len=0])"

    sub_field :checks, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=51)" do
      field :key, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=80)"
      field :at, String.t(), enforce: true, derives: "validate(enum=String[first::head])"

      field :state, String.t(),
        enforce: true,
        derives: "validate(enum=String[passed::failed::no_result])"

      field :seconds, non_neg_integer(), default: 0, derives: "validate(integer, min_len=0)"
      field :why, String.t(), derives: "validate(optional=[string, max_len=1000])"

      field :lines, list(String.t()),
        default: [],
        derives: "validate(list, max_len=100, each=[string, max_len=500])"
    end

    field :ended, String.t(),
      derives: "validate(optional=[enum=String[done::no_result::stopped]])"

    field :why, String.t(), derives: "validate(optional=[string, max_len=1000])"
    field :fits, boolean(), default: true, derives: "validate(boolean)"

    sub_field :refused, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=20)" do
      field :host, String.t(), enforce: true, derives: "validate(string, max_len=253)"
      field :times, pos_integer(), default: 1, derives: "validate(integer, min_len=1)"
    end
  end
end
