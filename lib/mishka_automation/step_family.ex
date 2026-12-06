# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily do
  @moduledoc """
  A family of step types: one section of the builder's library (#33), with its name, its colour and
  the step types it holds. The core's five are `triggers`, `ai`, `logic`, `actions` and `people`;
  an extension adds its own on `"automation:step_families"` (`MishkaAutomation.Plugins`), for
  example "SEO" holding its `seo.*` step types:

      defmodule MyExtension.StepFamilies.Seo do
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

  A step type sits in the first family that claims it, an extension's before the core's, so an
  extension can gather its own step types under its own name. A step type no family claims is not
  offered in the library, which is how the steps a group's rules make (`caught`, `recover`) stay
  out of it.
  """

  use GuardedStruct

  guardedstruct gettext: MishkaCmsCore.Gettext do
    field :key, String.t(),
      enforce: true,
      derives: "validate(string, regex=^[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)?$)",
      doc: "Unique among families; an extension's starts with its name and a dot."

    field :label, String.t(),
      enforce: true,
      translate: true,
      doc: "The name the library shows over its tiles."

    field :summary, String.t(),
      enforce: true,
      translate: true,
      doc: "One sentence on what its steps do."

    field :settings, module(), doc: "The guarded_struct module of its own options, or nil."

    field :tone, atom(),
      enforce: true,
      derives: "validate(enum=Atom[trigger::ai::action::cms::human::checks])",
      doc: "The colour of its tiles, one of the design's library tones."

    callback :member?, [info :: MishkaAutomation.StepType.info()], boolean(),
      doc:
        "Whether a step type, as `MishkaAutomation.StepType.info/1` describes it, belongs to the family."
  end
end

defmodule MishkaAutomation.StepFamilies.Triggers do
  @moduledoc "The core step family `triggers`: what starts a run. It holds the step types whose kind is a trigger's."
  use MishkaAutomation.StepFamily,
    key: "triggers",
    label: "Triggers",
    summary: "What starts a run.",
    tone: :trigger

  @impl true
  def member?(%{key: "trigger." <> _rest}), do: true
  def member?(_info), do: false
end

defmodule MishkaAutomation.StepFamilies.Ai do
  @moduledoc "The core step family `ai`: steps a model or an agent does."
  use MishkaAutomation.StepFamily,
    key: "ai",
    label: "AI",
    summary: "Steps a model or an agent does.",
    tone: :ai

  @impl true
  def member?(%{kind: kind}), do: kind in [:ai, :agent]
end

defmodule MishkaAutomation.StepFamilies.Logic do
  @moduledoc """
  The core step family `logic`: conditions, waits and the steps that split and join a run. The
  steps a group's rules make for it (`caught`, `recover`) are not offered.
  """
  use MishkaAutomation.StepFamily,
    key: "logic",
    label: "Logic",
    summary: "Conditions, waits, and steps that split and join a run.",
    tone: :action

  @made ~w(caught recover)

  @impl true
  def member?(%{key: key}) when key in @made, do: false
  def member?(%{kind: kind}), do: kind in [:branch, :auto]
end

defmodule MishkaAutomation.StepFamilies.Actions do
  @moduledoc "The core step family `actions`: steps that reach another system or the CMS."
  use MishkaAutomation.StepFamily,
    key: "actions",
    label: "Actions",
    summary: "Steps that reach another system or the CMS.",
    tone: :cms

  @impl true
  def member?(%{kind: kind}), do: kind == :tool
end

defmodule MishkaAutomation.StepFamilies.People do
  @moduledoc "The core step family `people`: a person decides, or a check stops a bad result."
  use MishkaAutomation.StepFamily,
    key: "people",
    label: "People and checks",
    summary: "A person decides, or a check stops a bad result.",
    tone: :human

  @made ~w(caught recover)

  @impl true
  def member?(%{key: key}) when key in @made, do: false
  def member?(%{kind: kind}), do: kind in [:human, :check]
end
