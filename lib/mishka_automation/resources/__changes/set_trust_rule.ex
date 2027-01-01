# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.SetTrustRule do
  @moduledoc """
  Gives a workflow its own rule (`rule`, `MishkaAutomation.Workflow.TrustRule`), or its site's again
  with none (`MishkaAutomation.Workflow :set_trust_rule`).

  Whoever may change its settings makes it as strict as the site's or stricter. A number that is easier
  than the site's of this moment (`MishkaAutomation.Workflow.Trust.looser/2`) is the same power as a raise
  before the rule is met, so it has the same gate: only who may raise anyway
  (`MishkaAutomation.Workflow.Trust.raiser?/1`), with a `reason`, and never while the workflow is failing.
  It is refused once the policies let the person change the workflow at all, so a person who may not hears
  that first.

  The ledger's line keeps the numbers before and after, the site's of this moment and which of the new ones
  were easier (the action's `evidence`). One read more, of its shown state, when a number is easier.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.Workflow.{Trust, TrustRule}

  @impl true
  def change(changeset, _opts, context) do
    case kept(Changeset.get_argument(changeset, :rule)) do
      {:ok, rule} -> put(changeset, rule, context.actor)
      {:error, message} -> Changeset.add_error(changeset, field: :rule, message: message)
    end
  end

  defp kept(nil), do: {:ok, nil}
  defp kept(rule), do: TrustRule.kept(rule)

  defp put(%{data: workflow} = changeset, rule, actor) do
    site = Trust.rule(workflow.site_id)
    looser = Trust.looser(Trust.rule_of(%{workflow | trust_rule: rule}), site)

    changeset
    |> Changeset.force_change_attribute(:trust_rule, rule)
    |> Changeset.set_argument(:evidence, %{
      "rule" => %{
        "from" => workflow.trust_rule,
        "to" => rule,
        "site" => Trust.own(site),
        "looser" => Enum.map(looser, &Atom.to_string/1)
      }
    })
    |> gated(looser, actor)
  end

  defp gated(changeset, [], _actor), do: changeset

  defp gated(changeset, _looser, actor) do
    changeset
    |> Helpers.foreseen(&refused(&1, actor))
    |> Changeset.before_action(&refused(&1, actor))
  end

  defp refused(changeset, actor) do
    case refusal(changeset, actor) do
      nil -> changeset
      {field, message} -> Changeset.add_error(changeset, field: field, message: message)
    end
  end

  defp refusal(%{data: workflow} = changeset, actor) do
    cond do
      not Trust.raiser?(actor) ->
        {:rule,
         gettext("Only a master or the site's owner may make its rule easier than the site's.")}

      blank?(Changeset.get_argument(changeset, :reason)) ->
        {:reason, gettext("Say why: its rule gets easier than the site's.")}

      failing?(workflow) ->
        {:rule, Trust.failing_text()}

      true ->
        nil
    end
  end

  defp blank?(reason), do: String.trim(reason || "") == ""

  defp failing?(workflow) do
    Ash.load!(workflow, [:shown_state], authorize?: false, tenant: workflow.site_id).shown_state ==
      :failing
  end
end
