# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RiskClass do
  @moduledoc """
  A risk class (#37, #121): a kind of action that waits for a person at every level, whatever the
  workflow's level says, such as a payment or a removal for good. The core's are `sign_in`,
  `payments`, `migrations`, `production` and `delete`; an extension adds its own on
  `"automation:risk_classes"` (`MishkaAutomation.Plugins`), and its classes are asked before the
  core's.

      defmodule MyExtension.RiskClass.Shipping do
        use MishkaAutomation.RiskClass,
          key: "my_extension.shipping",
          label: "Shipping",
          summary: "Sends a parcel that costs money to call back."

        @impl true
        def claims?(%{tool: %{name: "my_extension:parcel:" <> _action}}), do: true
        def claims?(_facts), do: false
      end

  A step gets its class from its type (`risk_class:` on `use MishkaAutomation.StepType`), or from
  the step itself, which may be stricter than its type and never looser
  (`MishkaAutomation.Trust.Gate.facts/2`). A tool of another extension (the core's
  `agent:operations`, `MishkaAutomation.Tools`) gets the class the first class that `claims?/1` it
  names, and then whatever the plugins of `"automation:tool_risks"` answer for it
  (`MishkaAutomation.Tools`), so a plugin names the class of its own tools. With no plugin, a tool
  that deletes is `delete` and any other has none.

  The values are checked when the class compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Plugins

  @typedoc """
  What a class is asked about: a tool of the Library (`tool`, a `MishkaAutomation.Tools` struct),
  or nil.
  """
  @type facts :: %{tool: map() | nil}

  guardedstruct do
    callback :claims?, [facts :: facts()], boolean(),
      doc: "Whether a tool of these facts is of this class, when no plugin names its class."
  end

  @doc """
  The key of the first class that claims `facts`, an extension's before the core's, or nil.
  `classes` are the classes to ask (`ordered/0`), asked of the plugins once for many tools.
  """
  @spec classify(facts(), [module()]) :: String.t() | nil
  def classify(facts, classes \\ ordered()) do
    case Enum.find(classes, & &1.claims?(facts)) do
      nil -> nil
      module -> Plugins.key(module)
    end
  end

  @doc "The keys of every risk class, after the plugins had their say."
  @spec known() :: [String.t()]
  def known, do: Enum.map(Plugins.all(:risk_classes), &Plugins.key/1)

  @doc "Every risk class, an extension's before the core's: what `classify/2` asks, in order."
  @spec ordered() :: [module()]
  def ordered do
    core = Plugins.core(:risk_classes)
    {_core, added} = :risk_classes |> Plugins.all() |> Enum.split_with(&(&1 in core))
    added ++ core
  end
end
