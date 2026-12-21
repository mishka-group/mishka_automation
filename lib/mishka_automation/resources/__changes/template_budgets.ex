# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.TemplateBudgets do
  @moduledoc """
  Sets the budgets a template gives the workflow made from it (`c:MishkaAutomation.Template.budgets/1`,
  kept in the draft's `metadata` under `budgets` by
  `MishkaAutomation.Resources.Changes.FromTemplate`), in the same transaction as
  `:create_from_template`, or as `:keep_template` for a try: a try the person does not keep never
  leaves a budget behind.

  They are set as the system, with the person as who set them. A workflow's budget is set by the
  owner of the level above it (`MishkaAutomation.Budget`), so nobody lifts a cap somebody else
  put; a workflow made a moment ago has none, and one more budget only ever holds it lower than
  its project's and its site's. After that only `:change` changes them, under its own rules.
  """

  use Ash.Resource.Change

  alias MishkaAutomation.Budget

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, workflow ->
      workflow |> given() |> set(workflow, context.actor)
    end)
  end

  defp given(%{template_try: true}), do: []

  defp given(%{draft: %{"metadata" => %{"budgets" => budgets}}}) when is_list(budgets),
    do: budgets

  defp given(_workflow), do: []

  defp set(budgets, workflow, actor) do
    Enum.reduce_while(budgets, {:ok, workflow}, fn budget, done ->
      case create(budget, workflow, actor) do
        {:ok, _budget} -> {:cont, done}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
  end

  defp create(budget, workflow, actor) do
    attrs =
      budget
      |> Map.take(["period", "cap"])
      |> Map.merge(%{"scope" => :workflow, "scope_id" => workflow.id})

    Ash.create(Budget, attrs,
      action: :set,
      tenant: workflow.site_id,
      actor: actor,
      authorize?: false
    )
  end
end
