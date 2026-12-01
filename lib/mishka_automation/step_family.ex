# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamily do
  @moduledoc """
  A family of step types: one section of the builder's library (#33), with its name, its colour and
  the step types it holds. The core's five are `triggers`, `ai`, `logic`, `actions` and `people`
  (`MishkaAutomation.StepFamilies`); an extension adds its own on `"automation:step_families"`
  (`MishkaAutomation.Plugins`), for example "SEO" holding its `seo.*` step types:

      defmodule MyExtension.StepFamilies.Seo do
        @behaviour MishkaAutomation.StepFamily
        use Gettext, backend: MishkaCmsCore.Gettext

        def key, do: "my_extension.seo"
        def label, do: gettext("SEO")
        def summary, do: gettext("Titles, outlines and meta tags.")
        def settings, do: nil
        def tone, do: :ai
        def member?(%{key: "my_extension." <> _rest}), do: true
        def member?(_info), do: false
      end

  A step type sits in the first family that claims it, an extension's before the core's, so an
  extension can gather its own step types under its own name. A step type no family claims is not
  offered in the library, which is how the steps a group's rules make (`caught`, `recover`) stay
  out of it.
  """

  @typedoc "The colour of a family's tiles, one of the design's library tones."
  @type tone :: :trigger | :ai | :action | :cms | :human | :checks

  @doc "Its key, unique among families."
  @callback key() :: String.t()
  @doc "The name the library shows over its tiles."
  @callback label() :: String.t()
  @doc "One sentence on what its steps do."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its own options, or nil."
  @callback settings() :: module() | nil
  @doc "The colour of its tiles."
  @callback tone() :: tone()

  @doc """
  Whether a step type, as `MishkaAutomation.StepType.info/1` describes it, belongs to the family.
  """
  @callback member?(MishkaAutomation.StepType.info()) :: boolean()
end
