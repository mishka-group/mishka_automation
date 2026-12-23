# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.ProviderCap do
  @moduledoc """
  A model provider's own cap (#272, #73): the most its models may cost its site in a calendar
  month (`cap` of `MishkaAutomation.ModelProvider.limits/1`, in US dollars; 0: none), read by the
  budget gate after the budgets of the call.

  What a provider spent is the sum of the month's day lines that carry its id
  (`MishkaAutomation.UsageDay`'s `provider_id`), not its kind: a site may have several providers of
  one kind, each with a cap of its own. What the calls in flight hold at it counts too.

  Inside the gate's transaction the provider's row is locked after the budgets, in the order of the
  ids, so calls at once near a cap pass one after another, as at a budget. No query for a provider
  with no cap; two for one or more with one (the locked rows, then one sum each).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.{ModelProvider, Spend}

  @typedoc "The capped providers of a call by id: the locked row and what the month and the calls in flight cost."
  @type standing :: %{String.t() => %{provider: ModelProvider.t(), spent: Decimal.t()}}

  @doc "The cap of `provider` a month, in US dollars; nil when it has none of its own."
  @spec cap(map()) :: Decimal.t() | nil
  def cap(provider) do
    case ModelProvider.limits(provider)["cap"] do
      cap when is_integer(cap) and cap > 0 -> Decimal.new(cap)
      _none -> nil
    end
  end

  @doc "What happens at the cap of `provider`: `:fallback`, `:stop` or `:ask`."
  @spec at_cap(map()) :: :fallback | :stop | :ask
  def at_cap(provider) do
    case ModelProvider.limits(provider)["at_cap"] do
      "stop" -> :stop
      "ask" -> :ask
      _fallback -> :fallback
    end
  end

  @doc "Locks the rows of those of `providers` (of `site_id`) that have a cap, until the transaction ends."
  @spec lock(String.t(), [ModelProvider.t()]) :: [ModelProvider.t()]
  def lock(site_id, providers) do
    case for(provider <- providers, cap(provider), uniq: true, do: provider.id) do
      [] ->
        []

      ids ->
        ModelProvider
        |> Ash.Query.filter(id in ^ids)
        |> Ash.Query.sort(id: :asc)
        |> Ash.Query.lock("FOR NO KEY UPDATE")
        |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    end
  end

  @doc "What each of the locked `providers` spent this month, with what `holds` (`InFlight.held/1`) hold at it."
  @spec standing(String.t(), [ModelProvider.t()], [map()]) :: standing()
  def standing(_site_id, [], _holds), do: %{}

  def standing(site_id, providers, holds) do
    spent = Spend.spent_by_providers(site_id, Enum.map(providers, & &1.id))

    Map.new(providers, fn %{id: id} = provider ->
      held = Spend.InFlight.at_provider(holds, id)
      {id, %{provider: provider, spent: Decimal.add(spent[id], held)}}
    end)
  end

  @doc "Whether a call that may cost `worst` fits under the cap of the provider `id`."
  @spec fits?(standing(), String.t(), Decimal.t()) :: boolean()
  def fits?(standing, id, worst) do
    with %{provider: provider, spent: spent} <- standing[id],
         %Decimal{} = cap <- cap(provider) do
      Decimal.lt?(spent, cap) and not Decimal.gt?(Decimal.add(spent, worst), cap)
    else
      _no_cap -> true
    end
  end

  @doc """
  What a call stopped at the cap says, and what a person can do: "Held: Anthropic's cap of the
  month is reached. Raise the cap in the provider's Limits, or wait for the next month."
  """
  @spec said(ModelProvider.t()) :: String.t()
  def said(%{name: name}),
    do:
      plain(
        "default",
        gettext_noop(
          "Held: {$name}'s cap of the month is reached. Raise the cap in the provider's Limits, or wait for the next month."
        ),
        name: name
      )

  @doc ~s(The cap of `provider` as a sentence names it: "Anthropic's cap of the month".)
  @spec named(ModelProvider.t()) :: String.t()
  def named(%{name: name}),
    do: plain("default", gettext_noop("{$name}'s cap of the month"), name: name)

  @doc "What the step's log says of a call that moved to the job's fallback at the cap."
  @spec moved(ModelProvider.t()) :: String.t()
  def moved(%{name: name}),
    do:
      plain(
        "default",
        gettext_noop("The fallback model was used: {$name}'s cap of the month is reached."),
        name: name
      )

  @doc """
  Marks this month as the one the people of the locked `provider` were told of its cap in; true for
  the first call that does, on any node. One query then, none after.
  """
  @spec first_this_month?(ModelProvider.t()) :: boolean()
  def first_this_month?(%{site_id: site_id, cap_told_for: told} = provider) do
    case Spend.days(site_id, :month).first do
      ^told ->
        false

      month ->
        provider
        |> Ash.Changeset.for_update(:cap_told, %{cap_told_for: month},
          tenant: site_id,
          context: %{private: %{ash_oban?: true}}
        )
        |> Ash.update!()

        true
    end
  end
end
