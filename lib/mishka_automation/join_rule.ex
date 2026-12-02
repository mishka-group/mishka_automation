# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule do
  @moduledoc """
  When a together or for-each group is done: asked by its gate each time a branch ends, under the
  gate's row lock (`MishkaAutomation.Resources.Changes.CloseGate`). The core's are `all` and
  `count` (`MishkaAutomation.JoinRules`); an extension adds its own on
  `"automation:join_rules"` (`MishkaAutomation.Plugins`).

      defmodule MyExtension.JoinRules.Majority do
        @behaviour MishkaAutomation.JoinRule
        use Gettext, backend: MishkaCmsCore.Gettext

        def key, do: "my_extension.majority"
        def label, do: gettext("More than half")
        def summary, do: gettext("Done once more than half of the branches succeeded.")
        def settings, do: nil
        def met?(%{ok: ok, total: total}, _options), do: ok * 2 > total
        def unmet(_counts, _options), do: :failed
      end

  **Pure and fast.** It runs inside the gate's transaction: it gets the counts
  (`%{total, needed, ok, failed, open}`) and its options, and never reads the database, calls a
  service or sleeps.
  """

  @typedoc "A gate's counts when a branch ended."
  @type counts :: %{
          total: non_neg_integer(),
          needed: non_neg_integer(),
          ok: non_neg_integer(),
          failed: non_neg_integer(),
          open: non_neg_integer()
        }

  @doc "Its key, unique among join rules."
  @callback key() :: String.t()
  @doc "The name a page shows."
  @callback label() :: String.t()
  @doc "One sentence on what it does."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own options, or nil."
  @callback settings() :: module() | nil

  @doc "Whether the group is done and has succeeded."
  @callback met?(counts(), options :: map()) :: boolean()

  @doc "How the group ends when no branch is open and `met?/2` said no; `:succeeded` when not given."
  @callback unmet(counts(), options :: map()) :: :succeeded | :failed

  @optional_callbacks unmet: 2
end
