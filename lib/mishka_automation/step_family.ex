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

  The shelves are shown in the list's order and asked in reverse: a step type sits in the first
  family, from the end of the list, that claims it, so an extension's (added at the end) claims
  before the core's, and `messages`, after `actions` in the core list, takes the `:tool` steps it
  names before Actions takes every other one. A plugin that replaces a family puts its own module
  of the same key in its place; one that drops a family leaves its step types to the next family
  that claims them (Send an email and Notify people fall back to Actions). A step type no family claims is not
  offered in the library, which is how the steps a group's rules make (`caught`, `recover`) stay
  out of it.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :tone, atom(),
      enforce: true,
      derives: "validate(enum=Atom[trigger::ai::action::cms::message::human::checks])",
      doc: "The colour of its tiles, one of the design's library tones."

    callback :member?, [info :: MishkaAutomation.StepType.t()], boolean(),
      doc:
        "Whether a step type, as `MishkaAutomation.StepType` values describes it, belongs to the family."
  end
end
