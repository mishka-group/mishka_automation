# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Check do
  @moduledoc """
  One check of what a coding agent hands in (#24): a module behind mishka_installer's event
  `"automation:coding:checks"` (the `:coding_checks` kind of `MishkaAutomation.Plugins`). Its command
  and its time are code, so a person picks checks and nobody types a command.

  It runs on the site's server runner, in a box, on a clean copy of the repository with the agent's
  commits applied (`MishkaAutomation.Coding.Checks.Work`). Its exit code is the answer: it passes or
  fails. It has no result when it could not say anything, and no result never counts as passed.

      defmodule Shop.Coding.Assets do
        use MishkaAutomation.Coding.Check,
          key: "assets",
          label: "Assets build",
          summary: "The front end still builds.",
          run: "mix assets.build",
          seconds: 600
      end
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :order, integer(),
      default: 100,
      derives: "validate(integer)",
      doc: "The small ones run and stand first."

    field :run, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=2000)",
      doc: "The shell line."

    field :needs, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=2000])",
      doc:
        "A shell line that fails when the repository has no such tool: then the check has no result."

    field :seconds, integer(),
      default: 600,
      derives: "validate(integer, min_len=1, max_len=3600)",
      doc: "How long it may take."

    field :setup, list(String.t()),
      default: [],
      derives: "validate(list, max_len=5, each=[string, not_empty, max_len=2000])",
      doc: "Shell lines that run once before all checks; the same line of two checks runs once."

    field :proves?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether it also runs on the agent's first commit alone, where it must fail: the evidence that a failing test came first."

    callback :hint,
             [lines :: [String.t()]],
             String.t() | nil,
             optional: true,
             doc:
               "One sentence for the agent on how to mend what failed, for the last `lines` the check printed."
  end
end
