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

      defmodule MyExtension.GroupModes.Pairs do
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

  use GuardedStruct

  @typedoc "What a mode compiles a group to: its steps and edges, where it is entered, and how it leaves."
  @type part :: %{
          key: String.t(),
          steps: [map()],
          edges: [map()],
          entry: String.t() | nil,
          exit: String.t() | nil,
          on: String.t()
        }

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Its key, unique among group modes."

    field :label, String.t(), enforce: true, translate: true, doc: "The name a page shows."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what it does."

    field :settings, module(), doc: "The guarded_struct module of its own options, or nil."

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
  end
end

defmodule MishkaAutomation.GroupModes.InOrder do
  @moduledoc "The core group mode `in_order` (the default): the members one after the other."
  use MishkaAutomation.GroupMode,
    key: "in_order",
    label: "In order",
    summary: "Runs its steps one after the other."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, _context), do: Parts.in_order(group, members)
end

defmodule MishkaAutomation.GroupModes.Together do
  @moduledoc "The core group mode `together`: every member at once; a join waits for them."
  use MishkaAutomation.GroupMode,
    key: "together",
    label: "Together",
    summary: "Runs its steps at the same time and waits for them."

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, %{rules: rules}), do: Parts.together(group, members, rules)
end

defmodule MishkaAutomation.GroupModes.ForEach do
  @moduledoc "The core group mode `for_each`: the members as a chain, once per item of the list at `rules.items`."
  use MishkaAutomation.GroupMode,
    key: "for_each",
    label: "For each item",
    summary: "Runs its steps once for each item of a list."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Workflow.Parts

  @impl true
  def compile(group, members, %{rules: rules}),
    do: Parts.for_each(group, members, items(group), rules)

  @impl true
  def check(group, _members) do
    case items(group) do
      nil -> {:error, gettext("Say which list a group that runs for each item goes through.")}
      _items -> :ok
    end
  end

  defp items(%{rules: %{items: items}}), do: items
  defp items(_group), do: nil
end
