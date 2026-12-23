# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Eval.Case do
  @moduledoc """
  The shape of one case a plugin ships on `"knowledge:eval:cases"`
  (`MishkaAutomation.Knowledge.Eval.Source`): its `name`, its `question`, what it `expect`s
  (each a map of `note_id`, `record_id`, `item_id`, `title`, `address` or `slug`), and the linked
  `source` or the `memory_id` it asks, the places it must come `within`, and whether it starts
  `held` back.
  """

  use GuardedStruct

  guardedstruct do
    field :name, String.t(),
      enforce: true,
      derives: "sanitize(trim, squish) validate(string, not_empty, max_len=120)"

    field :question, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=1000)"

    field :expect, list(map()), enforce: true, derives: "validate(list, not_empty)"
    field :source, String.t(), derives: "validate(optional=[string, not_empty, max_len=120])"
    field :memory_id, String.t(), derives: "validate(optional=[uuid])"
    field :within, integer(), default: 3, derives: "validate(integer, min_len=1, max_len=10)"
    field :held, boolean(), default: false, derives: "validate(boolean)"
  end
end
