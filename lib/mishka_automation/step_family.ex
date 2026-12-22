# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily do
  @moduledoc """
  A family of step types: one section of the builder's library (#33), with its name, its colour and
  the step types it holds. The core's six are `triggers`, `ai`, `logic`, `actions`, `messages` and
  `people`; an extension adds its own on `"automation:step_families"` (`MishkaAutomation.Plugins`), for
  example "SEO" holding its `seo.*` step types:

      defmodule MyExtension.StepFamily.Seo do
        use MishkaAutomation.StepFamily,
          key: "my_extension.seo",
          label: "SEO",
          summary: "Titles, outlines and meta tags.",
          tone: :ai

        @impl true
        def member?(%{key: "my_extension." <> _rest}), do: true
        def member?(_info), do: false
      end

  The values are checked when the family compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  The shelves are shown in the list's order and asked in reverse. `claim/2` is the one rule the
  Library, the builder's palette and the One step type page share:

    1. a step type that names its family (`family:` of `use MishkaAutomation.StepType`) sits in the
       registered family of that key;
    2. else in the first family, from the end of the list, whose `member?/1` claims it, so an
       extension's (added at the end) claims before the core's, and `messages`, after `actions`
       in the core list, takes the `:tool` steps it names before Actions takes every other one;
    3. else it is unclaimed: the Library and the builder show it under "Other steps", never
       hidden and never among the engine's own.

  The steps a group's rules make (`caught`, `recover`, `made?/1`) are never claimed: they are the
  Engine shelf, and the builder does not offer them. A plugin that replaces a family puts its own
  module of the same key in its place; one that drops a family leaves its step types to the next
  family that claims them (Send an email and Notify people fall back to Actions).

  A step type that names a family no plugin registers falls to rule 2 and is reported: one
  `Logger.warning/1` per step type and family each boot when a page first resolves it,
  `unregistered/2` for its plugin's page, and a failing test in
  `MishkaAutomation.Test.StepTypeCase`. The plugin registers its family in the same app, a family
  module plus a hook:

      defmodule MyExtension.AutomationStepFamilies do
        use MishkaInstaller.Event.Hook, event: "automation:step_families", initial: %{priority: 50}

        @impl true
        def call(%{modules: modules} = data),
          do: {:reply, %{data | modules: modules ++ [MyExtension.StepFamily.Seo]}}
      end
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Plugins

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :tone, atom(),
      enforce: true,
      derives: "validate(enum=Atom[trigger::ai::action::cms::message::human::checks])",
      doc: "The colour of its tiles, one of the design's library tones."

    callback :member?, [info :: MishkaAutomation.StepType.t()], boolean(),
      doc:
        "Whether a step type, as `MishkaAutomation.StepType` values describes it, belongs to the family."

    callback :later, [], [map()],
      optional: true,
      doc: """
      The steps the family will hold and does not yet, each `%{key:, label:, line:, icon:, before:}`:
      the builder's library draws them muted among the family's own, ahead of the step type
      `before`, and a press says `line` and adds nothing.
      """
  end

  @made ~w(caught recover)

  @doc "Whether `info` is a step type a group's rules make (`caught`, `recover`): the engine adds it, no family offers it."
  @spec made?(map()) :: boolean()
  def made?(%{key: key}), do: key in @made

  @doc """
  The family module of `families` (in shelf order, as `MishkaAutomation.Plugins.all/1` gives
  them) that holds the step type `info`, or nil when none does (see the moduledoc). A step type
  naming a family that is not among `families` is logged once per boot.
  """
  @spec claim(map(), [module()]) :: module() | nil
  def claim(info, families) do
    case made?(info) do
      true -> nil
      false -> families |> Enum.reverse() |> claimer(info)
    end
  end

  defp claimer(claimers, %{family: key} = info) when is_binary(key) do
    case Enum.find(claimers, &(Plugins.key(&1) == key)) do
      nil ->
        warn(info.key, key)
        Enum.find(claimers, & &1.member?(info))

      family ->
        family
    end
  end

  defp claimer(claimers, info), do: Enum.find(claimers, & &1.member?(info))

  @doc """
  The family key `info` names when none of `families` has it, or nil: a step type whose plugin
  forgot the family's hook.
  """
  @spec unregistered(map(), [module()]) :: String.t() | nil
  def unregistered(%{family: key}, families) when is_binary(key) do
    case Enum.any?(families, &(Plugins.key(&1) == key)) do
      true -> nil
      false -> key
    end
  end

  def unregistered(_info, _families), do: nil

  @doc """
  Why the step type `info` sits on Other steps, for its tile's tooltip: the family it names that
  no plugin of `families` registers, or that no family claims it.
  """
  @spec unclaimed_text(map(), [module()]) :: String.t()
  def unclaimed_text(info, families) do
    case unregistered(info, families) do
      nil ->
        gettext("No step family claims it.")

      family ->
        gettext("It asks for the family {$family}, which no plugin registers.", family: family)
    end
  end

  @doc """
  The sentence a developer reads when the step type `step` names the family `family` and no
  plugin registers it.
  """
  @spec unregistered_text(String.t(), String.t()) :: String.t()
  def unregistered_text(step, family),
    do:
      ~s(Step type "#{step}" names family "#{family}", and no plugin registers it on ) <>
        ~s("#{Plugins.event(:step_families)}".)

  # Once per step type and family each boot: a page's read is a cold path, never a run's.
  defp warn(step, family) do
    seen = {__MODULE__, :unregistered, step, family}

    with false <- :persistent_term.get(seen, false) do
      :persistent_term.put(seen, true)
      Logger.warning(unregistered_text(step, family))
    end
  end
end
