# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Alert do
  @moduledoc """
  Who hears that a budget is spent or near its line (#272), in the bell: whoever set it, and for a
  workflow's or a team's budget its owner; with neither, everyone on the site who holds all of
  Automation and so may raise it.

  `MishkaAutomation.Spend.Told` tells it once a period, whichever way the budget got there. Each
  notice links the budget's form, and has a switch on Settings and one of each person's own
  (`MishkaAutomation.Hooks.NoticeSettings`): `automation:budget:held` and
  `automation:budget:near`.

  A budget whose "When it is reached" is "Ask the owner with a card", and a provider whose Limits
  ask, open a card in Decisions instead (`MishkaAutomation.Spend.CapCard`), which tells whom it
  asks: whoever set the budget when they may raise it, else those who hold all of Automation; for a
  provider, those who set up the providers. The workflow's owner, when the card does not ask them,
  still hears the notice.

  `capped/2` tells of a model provider's own cap (`MishkaAutomation.Spend.ProviderCap`), once a month,
  as `automation:provider:capped`: those who may change the provider (the settings area), and the
  owner of the workflow whose step stopped.

  Two reads, the budget's name and its workflow, one more for who set it when it asks with a card,
  then the notices' insert or job.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{ModelProvider, Scope, Workflow}
  alias MishkaAutomation.Spend.{CapCard, ProviderCap}
  alias MishkaAutomation.Spend.Page, as: Money
  alias MishkaAutomationWeb.{Routes, Trust.Budgets.Cells}
  alias MishkaCmsCore.Accounts.User

  @all "admin:dashboard:automation:*"
  @settings "admin:dashboard:automation:settings"
  @permission "permission:"

  @notices %{
    held: {"automation:budget:held", gettext_noop("A budget is spent"), :error},
    near: {"automation:budget:near", gettext_noop("A budget is near its limit"), :warn}
  }

  @doc "Tells the people of `budget` that it is `:held` or `:near` its line, once `spent` is spent."
  @spec tell(:held | :near, map()) :: :ok
  def tell(moment, %{budget: budget, spent: spent, site_id: site_id}) do
    {type, title, severity} = Map.fetch!(@notices, moment)

    budget =
      Ash.load!(budget, [:name, :workflow, :team],
        tenant: site_id,
        authorize?: false,
        lazy?: true
      )

    MishkaCmsCore.Notify.deliver(
      %{
        type: type,
        title: title,
        body: body(moment, budget, spent),
        icon: "hero-banknotes",
        severity: severity,
        link: Routes.trust_path(budget: budget.id),
        source: "mishka_automation",
        metadata: %{"budget_id" => budget.id}
      },
      [site_id: site_id] ++ people(moment, budget)
    )

    :ok
  end

  @doc "Tells that the cap of `provider` is reached: a step of the workflow `workflow_id` (nil: none) stopped."
  @spec capped(map(), String.t() | nil) :: :ok
  def capped(%{site_id: site_id} = provider, workflow_id) do
    MishkaCmsCore.Notify.deliver(
      %{
        type: "automation:provider:capped",
        title: gettext_noop("A model provider reached its cap"),
        body:
          plain(
            "default",
            reached(ProviderCap.at_cap(provider)),
            name: provider.name,
            cap: provider |> ProviderCap.cap() |> Cells.cap()
          ),
        icon: "hero-banknotes",
        severity: :error,
        link: Routes.provider_path(provider.slug, "limits"),
        source: "mishka_automation",
        metadata: %{"provider_id" => provider.id}
      },
      [site_id: site_id, users: owners(workflow_id, site_id)] ++ setters(provider)
    )

    :ok
  end

  # Only at a cap that asks with a card do the stopped steps wait for room.
  defp reached(:ask),
    do:
      gettext_noop(
        "{$name}: its cap of {$cap} a month is reached. Runs stopped midway wait, and go on when it is raised or the month ends."
      )

  defp reached(_stops),
    do:
      gettext_noop(
        "{$name}: its cap of {$cap} a month is reached. Calls to it stop until the cap is raised or the month ends."
      )

  # Those who set up the providers: told by the card when the provider asks with one.
  defp setters(provider) do
    case ProviderCap.at_cap(provider) do
      :ask ->
        {:ok, _card} = CapCard.open_provider(provider, [@permission <> @settings])
        []

      _stops ->
        [tenant_permissions: ModelProvider.writers()]
    end
  end

  defp owners(nil, _site_id), do: []

  defp owners(workflow_id, site_id) do
    Workflow
    |> Ash.Query.filter(id == ^workflow_id and not is_nil(owner_id))
    |> Ash.Query.select([:id, :owner_id])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Enum.map(& &1.owner_id)
  end

  defp people(:held, %{at_limit: :ask} = budget) do
    asked = asked(budget)
    {:ok, _card} = CapCard.open_budget(budget, asked)
    [users: for(id <- [owner(budget)], is_binary(id), ("user:" <> id) not in asked, do: id)]
  end

  defp people(_moment, budget) do
    case Enum.uniq(for id <- [budget.set_by_id, owner(budget)], is_binary(id), do: id) do
      [] -> [tenant_permissions: @all]
      ids -> [users: ids]
    end
  end

  # Read with no tenant: a master who set it belongs to no site.
  defp asked(%{set_by_id: id} = budget) do
    with true <- is_binary(id),
         {:ok, setter} <- Ash.get(User, id, authorize?: false, tenant: nil),
         true <- Ash.can?(raising(budget, setter), setter) do
      ["user:" <> id]
    else
      _nobody_who_may -> [@permission <> @all]
    end
  end

  defp raising(%{site_id: site_id, cap: cap} = budget, setter),
    do:
      Ash.Changeset.for_update(
        budget,
        Scope.action(setter, :change),
        %{cap: Decimal.add(cap, 1)},
        Scope.opts(setter, site_id)
      )

  defp owner(%{workflow: %{owner_id: id}}), do: id
  defp owner(%{team: %{owner_id: id}}), do: id
  defp owner(_not_a_workflow), do: nil

  defp body(:held, budget, _spent),
    do:
      plain("default", held(budget.period),
        name: Cells.name_of(budget),
        cap: Cells.cap(budget.cap)
      )

  defp body(:near, budget, spent),
    do:
      plain("default", near(budget.period),
        name: Cells.name_of(budget),
        spent: Money.money(spent),
        cap: Cells.cap(budget.cap)
      )

  defp held(:month),
    do:
      gettext_noop(
        "{$name}: its budget of {$cap} a month is spent. Runs stopped midway wait, and go on when it is raised or the month ends."
      )

  defp held(:day),
    do:
      gettext_noop(
        "{$name}: its budget of {$cap} a day is spent. Runs stopped midway wait, and go on when it is raised or the day ends."
      )

  defp near(:month), do: gettext_noop("{$name}: {$spent} of {$cap} a month is spent.")
  defp near(:day), do: gettext_noop("{$name}: {$spent} of {$cap} a day is spent.")
end
