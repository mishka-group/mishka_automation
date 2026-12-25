# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Judge.Said do
  @moduledoc """
  What the judge answers about one rule (`MishkaAutomation.AI.Judge.Rule`): `verdict` (`yes`, `no` or
  `cannot_tell`), `why` in one sentence, and the `words` of the answer it points at.
  """
  use GuardedStruct

  guardedstruct do
    field :verdict, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(enum=String[yes::no::cannot_tell])",
      doc: "Whether the answer keeps the rule."

    field :why, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=1000)",
      doc: "Why, in one short sentence."

    field :words, String.t(),
      default: "",
      derives: "sanitize(trim) validate(string, max_len=2000)",
      doc: "The exact words of the answer that decide it, or empty."
  end
end
