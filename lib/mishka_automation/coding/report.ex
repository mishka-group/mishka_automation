# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Report do
  @moduledoc """
  What a machine tells the site of one try of one task (#24): the lines its agent wrote, how far it
  is and, with `ended`, that it stopped. `builder/1` is the only way in, since all of it comes from
  outside: a key nobody named is refused, and every text and list has a size.

  Every `number` of a line is one more than the line before it, across the whole try, so a report
  sent twice adds nothing. `cost` is what the agent's own program says it spent, and is shown as
  the machine's claim. `test/fixtures/coding/report.json` is one report both sides are tested
  against.

  | Field | What it is |
  |---|---|
  | `task`, `attempt` | as the envelope named them (`MishkaAutomation.Coding.Envelope`) |
  | `session` | the agent's own id of the conversation, to go on with it later |
  | `lines` | `number`, the `turn` it belongs to, its `tag` (`turn` or `git`) and its `text` |
  | `turn`, `cost` | how many turns so far, and US dollars so far |
  | `ended` | `done`, `stopped`, `limit` (its minutes or dollars) or `failed`; nothing while it works |
  | `why` | one sentence on how it ended |
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :task, String.t(), enforce: true, derives: "validate(uuid)"
    field :attempt, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
    field :session, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"

    field :turn, non_neg_integer(), default: 0, derives: "validate(integer, min_len=0)"
    field :cost, number(), derives: "validate(optional=[number, min_len=0])"

    sub_field :lines, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      derives: "validate(list, max_len=200)" do
      field :number, pos_integer(), enforce: true, derives: "validate(integer, min_len=1)"
      field :turn, non_neg_integer(), default: 0, derives: "validate(integer, min_len=0)"
      field :tag, String.t(), default: "turn", derives: "validate(enum=String[turn::git])"

      field :text, String.t(),
        enforce: true,
        derives: "sanitize(no_control, trim) validate(string, not_empty, max_len=2000)"
    end

    field :ended, String.t(),
      derives: "validate(optional=[enum=String[done::stopped::limit::failed]])"

    field :why, String.t(),
      derives: "sanitize(no_control, squish) validate(optional=[string, max_len=500])"
  end
end
