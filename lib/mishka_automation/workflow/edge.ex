# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Workflow.Edge do
  @moduledoc """
  A path from one step to the next, taken when the first ends with `on` (one of its step type's
  outcomes, or `error`). An edge back to an earlier step makes a loop, and must say how often it
  may be taken (`max_visits`), so no run loops forever. When the cap is used up the run goes to
  `exhausted_to` (the `exhausted` edge of #12); with `ends_at_cap` its path ends there, as a step
  with no edge onwards ends it; with neither it fails.

  An edge `MishkaAutomation.Workflow.Draft.compile/1` makes remembers where it came from: the
  Builder's group it joins steps inside (`group`), or the pipe it carries (`pipe`, its place
  from 1), so a problem found on it is shown there.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :from, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40)"

    field :to, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40)"

    field :on, String.t(),
      default: "ok",
      derives: "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z][a-z0-9_]*$)"

    field :max_visits, integer(), derives: "validate(optional=[integer, min_len=1, max_len=100])"

    field :exhausted_to, String.t(),
      derives: "sanitize(trim, downcase) validate(optional=[string, max_len=40])",
      doc: "The step a run goes to when this edge's `max_visits` is used up."

    field :ends_at_cap, boolean(),
      derives: "validate(optional=[boolean])",
      doc:
        "When true and it has no `exhausted_to`, the path ends once this edge's `max_visits` is used up, instead of failing."

    field :group, String.t(),
      derives:
        "sanitize(trim, downcase) validate(optional=[string, max_len=24, regex=^[a-z][a-z0-9_]*$])"

    field :pipe, integer(), derives: "validate(optional=[integer, min_len=1, max_len=2000])"
  end
end
