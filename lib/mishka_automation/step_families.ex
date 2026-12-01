# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepFamilies.Triggers do
  @moduledoc "The core step family `triggers`: what starts a run. It holds the step types whose kind is a trigger's."
  @behaviour MishkaAutomation.StepFamily
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "triggers"
  @impl true
  def label, do: gettext("Triggers")
  @impl true
  def summary, do: gettext("What starts a run.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :trigger
  @impl true
  def member?(%{key: "trigger." <> _rest}), do: true
  def member?(_info), do: false
end

defmodule MishkaAutomation.StepFamilies.Ai do
  @moduledoc "The core step family `ai`: steps a model or an agent does."
  @behaviour MishkaAutomation.StepFamily
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "ai"
  @impl true
  def label, do: gettext("AI")
  @impl true
  def summary, do: gettext("Steps a model or an agent does.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :ai
  @impl true
  def member?(%{kind: kind}), do: kind in [:ai, :agent]
end

defmodule MishkaAutomation.StepFamilies.Logic do
  @moduledoc """
  The core step family `logic`: conditions, waits and the steps that split and join a run. The
  steps a group's rules make for it (`caught`, `recover`) are not offered.
  """
  @behaviour MishkaAutomation.StepFamily
  use Gettext, backend: MishkaCmsCore.Gettext

  @made ~w(caught recover)

  @impl true
  def key, do: "logic"
  @impl true
  def label, do: gettext("Logic")
  @impl true
  def summary, do: gettext("Conditions, waits, and steps that split and join a run.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :action
  @impl true
  def member?(%{key: key}) when key in @made, do: false
  def member?(%{kind: kind}), do: kind in [:branch, :auto]
end

defmodule MishkaAutomation.StepFamilies.Actions do
  @moduledoc "The core step family `actions`: steps that reach another system or the CMS."
  @behaviour MishkaAutomation.StepFamily
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "actions"
  @impl true
  def label, do: gettext("Actions")
  @impl true
  def summary, do: gettext("Steps that reach another system or the CMS.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :cms
  @impl true
  def member?(%{kind: kind}), do: kind == :tool
end

defmodule MishkaAutomation.StepFamilies.People do
  @moduledoc "The core step family `people`: a person decides, or a check stops a bad result."
  @behaviour MishkaAutomation.StepFamily
  use Gettext, backend: MishkaCmsCore.Gettext

  @made ~w(caught recover)

  @impl true
  def key, do: "people"
  @impl true
  def label, do: gettext("People and checks")
  @impl true
  def summary, do: gettext("A person decides, or a check stops a bad result.")
  @impl true
  def settings, do: nil
  @impl true
  def tone, do: :human
  @impl true
  def member?(%{key: key}) when key in @made, do: false
  def member?(%{kind: kind}), do: kind in [:human, :check]
end
