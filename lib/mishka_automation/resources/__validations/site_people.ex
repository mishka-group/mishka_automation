# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.SitePeople do
  @moduledoc """
  The people a row names are people of its own site, or masters: an alert's `people`
  (`MishkaAutomation.Alert`), the people a new workflow's cards ask (`answered_by` of
  `MishkaAutomation.Workflow`'s `:create`), the person a level request's line was seen by
  (`by_id` of `MishkaAutomation.Wait`'s `:put_evidence`). Every id must be such an account, read
  in one count, so a site's row never reaches, nor shows the name of, a person of another site.

  `field` names the attribute or argument that holds the ids, one or a list (`:people` when none
  is given); none passes.

  `held` is a function of the changeset that answers the ids the row names already: they may stay,
  though one of them left the site since, so a change of the others is not refused for them.

  `masters: :to_masters` lets only a master actor (`MishkaCmsCore.Accounts.AdminSite.master?/1`,
  one acting for a site too) name a master: a site's own admin may name only people of its site,
  as the picker offers them (`MishkaAutomationWeb.Pickers.people/2`), so a forged id of a master
  is refused as one of another site is. With no actor (the system) masters stay allowed. The
  default, `masters: :always`, lets anyone name a master.

  `answer: true` takes only people who can open Decisions, masters too
  (`MishkaAutomation.Decisions.People.opens_decisions/0`), and no bot's account: those the picker of who
  answers the cards of a workflow offers (`MishkaAutomationWeb.Pickers.card_people/2`), in the same count.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Bots.Account
  alias MishkaAutomation.Decisions

  @impl true
  def init(opts) do
    case Keyword.get(opts, :masters, :always) do
      masters when masters in [:always, :to_masters] ->
        {:ok, opts |> Keyword.put_new(:field, :people) |> Keyword.put(:masters, masters)}

      other ->
        {:error, "masters must be :always or :to_masters, got: #{inspect(other)}"}
    end
  end

  @impl true
  def validate(changeset, opts, context) do
    people =
      changeset
      |> Ash.Changeset.get_argument_or_attribute(opts[:field])
      |> List.wrap()
      |> Enum.uniq()

    site_id = Ash.Changeset.get_attribute(changeset, :site_id) || changeset.to_tenant

    masters? = masters?(opts[:masters], Map.get(context, :actor))
    people = people -- held(opts[:held], changeset)

    cond do
      people == [] -> :ok
      is_binary(site_id) and count(people, site_id, masters?, opts) == length(people) -> :ok
      true -> {:error, field: opts[:field], message: refusal(opts[:answer])}
    end
  end

  defp refusal(true), do: gettext("Pick people who can open Decisions.")
  defp refusal(_anyone), do: gettext("Pick people of this site.")

  defp held(nil, _changeset), do: []
  defp held(held, changeset), do: held.(changeset)

  defp masters?(:always, _actor), do: true
  defp masters?(:to_masters, nil), do: true
  defp masters?(:to_masters, actor), do: MishkaCmsCore.Accounts.AdminSite.master?(actor)

  defp count(people, site_id, masters?, opts) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(
      id in ^people and ((^masters? and is_nil(site_id)) or site_id == ^site_id)
    )
    |> answering(opts[:answer])
    |> Ash.count(authorize?: false, tenant: nil)
    |> case do
      {:ok, count} -> count
      {:error, _error} -> 0
    end
  end

  defp answering(query, true),
    do:
      Ash.Query.filter(
        query,
        ^Decisions.People.opens_decisions() and ^Account.person_expr()
      )

  defp answering(query, _anyone), do: query
end
