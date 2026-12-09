# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule do
  @moduledoc """
  When a together or for-each group is done: asked by its gate each time a branch ends, under the
  gate's row lock (`MishkaAutomation.Resources.Changes.CloseGate`). The core's are `all`,
  `count`, `approvals` and `script` (a Lua expression, `MishkaAutomation.JoinRule.Script`); an extension adds its own on `"automation:join_rules"` (`MishkaAutomation.Plugins`).

      defmodule MyExtension.JoinRule.Majority do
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
  (`%{total, needed, ok, refused, failed, open}`) and its options, and never reads the database,
  calls a service or sleeps.

  `refused` counts the branches among `ok` that ended because a person said no (a rejected or
  ended card with no pipe for that answer): they finished, but what they asked for was refused. A
  rule that counts the branches that succeeded, such as the core's `count` and `approvals`, takes
  them out (`approved/1`); `all` waits for every branch to finish, a refused one too.

  ## How many it needs

  A rule with `counted: true` takes the group's `count` (the builder's "How many"), handed to it
  as `needed` (at most the number of branches); any other rule gets the number of branches. A
  rule that can tell early that the group can never be done answers `lost?/2`: the gate then
  closes at once as `unmet/2` answers, and the branches still open are skipped.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "A gate's counts when a branch ended."
  @type counts :: %{
          total: non_neg_integer(),
          needed: non_neg_integer(),
          ok: non_neg_integer(),
          refused: non_neg_integer(),
          failed: non_neg_integer(),
          open: non_neg_integer()
        }

  guardedstruct do
    field :counted, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether it takes the group's count (how many) as `needed`."

    callback :met?, [counts :: counts(), options :: map()], boolean(),
      doc: "Whether the group is done and has succeeded."

    callback :unmet, [counts :: counts(), options :: map()], :succeeded | :failed,
      doc:
        "How the group ends when no branch is open and `met?/2` said no; `:succeeded` when not given.",
      optional: true

    callback :lost?, [counts :: counts(), options :: map()], boolean(),
      doc:
        "Whether the group can no longer be done while branches are still open; it then closes as `unmet/2`. False when not given.",
      optional: true
  end

  @doc """
  The branches of `counts` that succeeded and that no person refused: `ok - refused`. A rule that
  counts successes reads this, so a rejected card never counts as one.
  """
  @spec approved(counts()) :: integer()
  def approved(%{ok: ok} = counts), do: ok - Map.get(counts, :refused, 0)
end
