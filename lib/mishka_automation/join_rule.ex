# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule do
  @moduledoc """
  When a together or for-each group is done: asked by its gate each time a branch ends, under the
  gate's row lock (`MishkaAutomation.Resources.Changes.CloseGate`). The core's are `all` and
  `count`; an extension adds its own on `"automation:join_rules"` (`MishkaAutomation.Plugins`).

      defmodule MyExtension.JoinRules.Majority do
        use MishkaAutomation.JoinRule,
          key: "my_extension.majority",
          label: "More than half",
          summary: "Done once more than half of the branches succeeded."

        @impl true
        def met?(%{ok: ok, total: total}, _options), do: ok * 2 > total

        @impl true
        def unmet(_counts, _options), do: :failed
      end

  The values are checked when the rule compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  **Pure and fast.** It runs inside the gate's transaction: it gets the counts
  (`%{total, needed, ok, failed, open}`) and its options, and never reads the database, calls a
  service or sleeps.
  """

  use GuardedStruct

  @typedoc "A gate's counts when a branch ended."
  @type counts :: %{
          total: non_neg_integer(),
          needed: non_neg_integer(),
          ok: non_neg_integer(),
          failed: non_neg_integer(),
          open: non_neg_integer()
        }

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Its key, unique among join rules."

    field :label, String.t(), enforce: true, translate: true, doc: "The name a page shows."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what it does."

    field :settings, module(), doc: "The guarded_struct module of its own options, or nil."

    callback :met?, [counts :: counts(), options :: map()], boolean(),
      doc: "Whether the group is done and has succeeded."

    callback :unmet, [counts :: counts(), options :: map()], :succeeded | :failed,
      doc:
        "How the group ends when no branch is open and `met?/2` said no; `:succeeded` when not given.",
      optional: true
  end
end

defmodule MishkaAutomation.JoinRules.All do
  @moduledoc "The core join rule `all` (the default): the group is done when every branch succeeded."
  use MishkaAutomation.JoinRule,
    key: "all",
    label: "Every branch",
    summary: "Waits for every branch."

  @impl true
  def met?(%{ok: ok, total: total}, _options), do: ok >= total
end

defmodule MishkaAutomation.JoinRules.Count do
  @moduledoc """
  The core join rule `count`: the group is done when `needed` branches **succeeded** (the
  join's `count`, owner 2026-12-01); the branches still running are then skipped. When every
  branch ended first, it ends as succeeded and hands every entry on.
  """
  use MishkaAutomation.JoinRule,
    key: "count",
    label: "A number of them",
    summary: "Done once that many branches succeeded; the rest are skipped."

  @impl true
  def met?(%{ok: ok, needed: needed}, _options), do: ok >= needed
end
