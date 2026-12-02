# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.GroupMode do
  @moduledoc """
  How a group's members run: a small compiler from the group and its members to plain steps and
  edges (`MishkaAutomation.Workflow.Draft.compile/1`); the engine never sees a group. The core's
  are `in_order`, `together` and `for_each` (`MishkaAutomation.GroupModes`); an extension adds
  its own on `"automation:group_modes"` (`MishkaAutomation.Plugins`), usually a few lines over
  `MishkaAutomation.Workflow.Parts`. A mode makes only steps of registered step types, so the
  engine needs no change for it.
  """

  @typedoc "What a mode compiles a group to: its steps and edges, where it is entered, and how it leaves."
  @type part :: %{
          key: String.t(),
          steps: [map()],
          edges: [map()],
          entry: String.t() | nil,
          exit: String.t() | nil,
          on: String.t()
        }

  @doc "Its key, unique among group modes."
  @callback key() :: String.t()
  @doc "The name a page shows."
  @callback label() :: String.t()
  @doc "One sentence on what it does."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own options, or nil."
  @callback settings() :: module() | nil

  @doc """
  Compiles `group` with its `members` (its steps, in order) to a part. `context.rules` holds the
  group's rules with every empty one filled (`MishkaAutomation.Workflow.GroupRules`); a mode that
  makes a join step hands them on as its settings.
  """
  @callback compile(group :: map(), members :: [map()], context :: %{rules: map()}) :: part()

  @doc "A mode's own rule on a group, beside the draft's; `:ok` when not given."
  @callback check(group :: map(), members :: [map()]) :: :ok | {:error, String.t()}

  @optional_callbacks check: 2
end
