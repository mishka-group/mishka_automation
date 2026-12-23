# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupMode do
  @moduledoc """
  How a group's members run: a small compiler from the group and its members to plain steps and
  edges (`MishkaAutomation.Workflow.Draft.compile/1`); the engine never sees a group. The core's
  are `in_order`, `together` and `for_each`; an extension adds its own on
  `"automation:group_modes"` (`MishkaAutomation.Plugins`), usually a few lines over
  `MishkaAutomation.Workflow.Parts`. A mode makes only steps of registered step types, so the
  engine needs no change for it.

      defmodule MyExtension.GroupMode.Pairs do
        use MishkaAutomation.GroupMode,
          key: "my_extension.pairs",
          label: "Two by two",
          summary: "Runs its steps two at a time."

        @impl true
        def compile(group, members, %{rules: rules}), do: MyExtension.pairs(group, members, rules)
      end

  The values are checked when the mode compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  @typedoc "What a mode compiles a group to: its steps and edges, where it is entered, and how it leaves."
  @type part :: %{
          key: String.t(),
          steps: [map()],
          edges: [map()],
          entry: String.t() | nil,
          exit: String.t() | nil,
          on: String.t()
        }

  guardedstruct do
    callback :compile,
             [group :: map(), members :: [map()], context :: %{rules: map()}],
             part(),
             doc: """
             Compiles `group` with its `members` (its steps, in order) to a part. `context.rules` holds the
             group's rules with every empty one filled (`MishkaAutomation.Workflow.GroupRules`); a mode that
             makes a join step hands them on as its settings.
             """

    callback :check, [group :: map(), members :: [map()]], :ok | {:error, String.t()},
      doc: "A mode's own rule on a group, beside the draft's; `:ok` when not given.",
      optional: true

    callback :hands_on, [], String.t(),
      doc: """
      What a later group reads of a group of this mode, in one sentence of English for an agent
      (`workflows.read_graph`), with `<group>` for its key; not given when that is only what its
      steps answered.
      """,
      optional: true
  end
end
