# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily do
  @moduledoc """
  A family of step types: one section of the builder's library (#33), with its name, its colour and
  the step types it holds. The core's five are `triggers`, `ai`, `logic`, `actions` and `people`;
  an extension adds its own on `"automation:step_families"` (`MishkaAutomation.Plugins`), for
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

  A step type sits in the first family that claims it, an extension's before the core's, so an
  extension can gather its own step types under its own name. A step type no family claims is not
  offered in the library, which is how the steps a group's rules make (`caught`, `recover`) stay
  out of it.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :tone, atom(),
      enforce: true,
      derives: "validate(enum=Atom[trigger::ai::action::cms::human::checks])",
      doc: "The colour of its tiles, one of the design's library tones."

    callback :member?, [info :: MishkaAutomation.StepType.info()], boolean(),
      doc:
        "Whether a step type, as `MishkaAutomation.StepType.info/1` describes it, belongs to the family."
  end
end
