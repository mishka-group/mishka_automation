# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.StepFamily.Notices do
  @moduledoc """
  A test extension's own `messages` family, put in place of the core's by
  `MishkaAutomation.Test.Hooks.ProbeMessagesReplaced`: named "Notices", it claims only Send an
  email, so Notify people falls back to Actions.
  """
  use MishkaAutomation.StepFamily,
    key: "messages",
    label: "Notices",
    summary: "Emails the site sends.",
    tone: :message

  @impl true
  def member?(%{key: "cms.send_email"}), do: true
  def member?(_info), do: false
end

defmodule MishkaAutomation.Test.Hooks.ProbeMessagesReplaced do
  @moduledoc """
  A test extension on `"automation:step_families"` that replaces the core's `messages` family with
  its own module of the same key (`MishkaAutomation.Test.StepFamily.Notices`).
  """

  alias MishkaAutomation.Plugins

  def call(%{modules: modules} = data) do
    replaced =
      Enum.map(modules, fn module ->
        case Plugins.key(module) do
          "messages" -> MishkaAutomation.Test.StepFamily.Notices
          _other -> module
        end
      end)

    {:reply, %{data | modules: replaced}}
  end
end

defmodule MishkaAutomation.Test.Hooks.ProbeMessagesDropped do
  @moduledoc """
  A test extension on `"automation:step_families"` that drops the core's `messages` family, so the
  steps it claimed fall back to Actions.
  """

  alias MishkaAutomation.Plugins

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: Enum.reject(modules, &(Plugins.key(&1) == "messages"))}}
end

defmodule MishkaAutomation.Test.StepFamily.ProbeSeo do
  @moduledoc """
  A test extension's own family "SEO" (#190): it holds the step type that names it and claims
  `probe.member` by its `member?/1`.
  """
  use MishkaAutomation.StepFamily,
    key: "probe.seo",
    label: "SEO",
    summary: "Titles, outlines and meta tags.",
    tone: :ai

  @impl true
  def member?(%{key: "probe.member"}), do: true
  def member?(_info), do: false
end

defmodule MishkaAutomation.Test.StepType.ProbeOutline do
  @moduledoc "A test step type that names its family, `probe.seo`, and no family claims by kind."
  use MishkaAutomation.StepType,
    key: "probe.outline",
    label: "Outline a page",
    summary: "Drafts a heading outline.",
    family: "probe.seo",
    kind: :ai,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end

defmodule MishkaAutomation.Test.StepType.ProbeMember do
  @moduledoc "A test step type with no `family:`, claimed by `ProbeSeo.member?/1`."
  use MishkaAutomation.StepType,
    key: "probe.member",
    label: "Count the words",
    summary: "Counts the words of a page.",
    kind: :branch,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end

defmodule MishkaAutomation.Test.StepType.ProbeNowhere do
  @moduledoc """
  A test step type that names a family no plugin registers, `probe.nowhere`: People claims it by
  its kind, and with People dropped (`MishkaAutomation.Test.Hooks.ProbePeopleDropped`) no family
  does.
  """
  use MishkaAutomation.StepType,
    key: "probe.nowhere",
    label: "Check nowhere",
    summary: "Asks for a family that is not there.",
    family: "probe.nowhere",
    kind: :check,
    effect: :none,
    repeat: :harmless,
    outcomes: ["ok"]

  @impl Jido.Action
  def run(_params, _context), do: {:ok, %{outcome: "ok", output: %{}}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeSeoFamilies do
  @moduledoc "A test extension on `\"automation:step_families\"` that adds its SEO family."
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.StepFamily.ProbeSeo]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbeSeoSteps do
  @moduledoc "A test extension on `\"automation:step_types\"` that adds the probe step types of #190."
  alias MishkaAutomation.Test.StepType.{ProbeMember, ProbeNowhere, ProbeOutline}

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [ProbeOutline, ProbeMember, ProbeNowhere]}}
end

defmodule MishkaAutomation.Test.Hooks.ProbePeopleDropped do
  @moduledoc """
  A test extension on `"automation:step_families"` that drops the core's `people` family, so the
  step types only it claimed are claimed by none.
  """

  alias MishkaAutomation.Plugins

  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: Enum.reject(modules, &(Plugins.key(&1) == "people"))}}
end
