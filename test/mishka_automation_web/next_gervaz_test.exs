# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.NextGervazTest do
  @moduledoc """
  What `MishkaAutomationWeb.NextGervaz` takes from mishka_gervaz 0.0.17: with it a choice that only
  opens other fields is no change, in the forms that make something new and in no form that also
  edits what is kept. With an older one every field marks its form as before.
  """

  use ExUnit.Case, async: true

  alias MishkaAutomation.Coding.Machines.PairForm
  alias MishkaAutomation.Coding.Tasks.TaskForm
  alias MishkaAutomation.Evals.Page.{SuiteForm, WorkflowCaseForm}
  alias MishkaAutomation.Knowledge.Page.CaptureForm
  alias MishkaAutomation.Library.SkillTrialForm
  alias MishkaAutomation.Triggers.TriggerForm
  alias MishkaAutomation.Trust.BudgetForm
  alias MishkaAutomationWeb.NextGervaz
  alias MishkaGervaz.ResourceInfo

  @only_opens [
    {MishkaAutomation.KnowledgeNote, [:kind]},
    {MishkaAutomation.KnowledgeSource, [:kind]},
    {MishkaAutomation.Workflow, [:how_often, :start_with, :trigger_type]},
    {MishkaAutomation.Alert, [:source]},
    {MishkaAutomation.LogExport, [:holds]},
    {CaptureForm, [:source]},
    {SkillTrialForm, [:from]},
    {TaskForm, [:from]},
    {PairForm, [:kind]},
    {BudgetForm, [:scope]},
    {SuiteForm, [:from, :subject]}
  ]

  @also_edits [
    MishkaAutomation.Connection,
    MishkaAutomation.HubServer,
    TriggerForm,
    WorkflowCaseForm
  ]

  for {form, choices} <- @only_opens do
    test "#{inspect(form)}: only its opening choice is no change" do
      expected = if NextGervaz.opens?(), do: unquote(choices), else: []
      assert no_change(unquote(form)) == expected
    end
  end

  for form <- @also_edits do
    test "#{inspect(form)} edits what is kept too, so every choice there is a change" do
      assert no_change(unquote(form)) == []
    end
  end

  defp no_change(form) do
    form
    |> ResourceInfo.form_fields()
    |> Enum.filter(&match?(%{marks_dirty: false}, &1))
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end
end
