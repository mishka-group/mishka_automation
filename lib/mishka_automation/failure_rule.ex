# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.FailureRule do
  @moduledoc """
  What one failed step or branch does to its group. The core's are `fail` (shown as "Stop") and
  `continue` ("Carry on"); an extension adds its own on `"automation:failure_rules"`
  (`MishkaAutomation.Plugins`).

      defmodule MyExtension.FailureRules.Tolerate do
        use MishkaAutomation.FailureRule,
          key: "my_extension.tolerate",
          label: "Tolerate one",
          summary: "The group fails on the second failure.",
          chain: :skip

        @impl true
        def on_failed(%{failed: failed}, _options), do: if(failed > 1, do: :close, else: :open)
      end

  The values are checked when the rule compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  In a together or for-each group the gate asks `on_failed/2` each time a branch fails, under its
  row lock: `:close` closes the gate as failed, `:open` hands the failure on. **Pure and fast**,
  as `MishkaAutomation.JoinRule`. In an in-order group there are no branches to count, so
  `chain` says what the rule means there: `:stop` (as `fail`) or `:skip` (as `continue`).
  """

  use GuardedStruct

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Its key, unique among failure rules."

    field :label, String.t(), enforce: true, translate: true, doc: "The name a page shows."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what it does."

    field :settings, module(), doc: "The guarded_struct module of its own options, or nil."

    field :chain, atom(),
      enforce: true,
      derives: "validate(enum=Atom[stop::skip])",
      doc: "What the rule means in an in-order group."

    callback :on_failed,
             [counts :: MishkaAutomation.JoinRule.counts(), options :: map()],
             :close | :open, doc: "A branch failed: close the gate as failed, or keep it open."
  end
end

defmodule MishkaAutomation.FailureRules.Fail do
  @moduledoc "The core failure rule `fail` (the default, shown as \"Stop\"): one failure fails the group at once."
  use MishkaAutomation.FailureRule,
    key: "fail",
    label: "Stop",
    summary: "The group stops at once and has failed; the other branches are skipped.",
    chain: :stop

  @impl true
  def on_failed(_counts, _options), do: :close
end

defmodule MishkaAutomation.FailureRules.Continue do
  @moduledoc "The core failure rule `continue` (\"Carry on\"): a failure is noted and handed on; the group does not fail for it."
  use MishkaAutomation.FailureRule,
    key: "continue",
    label: "Carry on",
    summary: "The failure is noted and the rest goes on.",
    chain: :skip

  @impl true
  def on_failed(_counts, _options), do: :open
end
