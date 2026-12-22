# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.CapCard do
  @moduledoc """
  The decision card of a cap that was reached (#272): a budget whose "When it is reached" is "Ask
  the owner with a card", or a model provider whose Limits say so. A `MishkaAutomation.Wait` of
  purpose `:cap`, of the card class `cap` (`MishkaAutomation.CardClass.Cap`), with no run, in
  Decisions with every other card.

  It is a question with one field, the new cap in US dollars, more than the one reached. Answering
  it raises the cap to that amount as the person who answers
  (`MishkaAutomation.Resources.Changes.CapAnswered`), so the budget's or the provider's own
  policies say who may; it never takes a cap away. The runs that wait for room go on then (#287).
  Rejecting it leaves the cap, and those runs wait until the period ends.

  The budget gate opens one card a period (`MishkaAutomation.Spend.Alert`), and Decisions tells
  the people it asks. It waits until the period ends, and closes when the cap is changed elsewhere
  (`MishkaAutomation.Resources.Changes.CloseCapCard`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Decisions.Settings, as: Cards
  alias MishkaAutomation.Resources.Changes.Helpers
  alias MishkaAutomation.{Run, Spend, Wait}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Trust.Budgets.Cells

  @doc """
  Opens the card of `budget`, held, its name loaded; `asked` is who answers it, as a wait's `asked`
  says it (`["user:<id>"]`, `["permission:<name>"]`).
  """
  @spec open_budget(map(), [String.t()]) :: {:ok, Wait.t()} | {:error, term()}
  def open_budget(%{site_id: site_id, period: period, cap: cap} = budget, asked) do
    name = Cells.name_of(budget)

    open(site_id, period, asked, %{
      "title" => plain("default", gettext_noop("Raise the budget of {$name}?"), name: name),
      "subject" => plain("default", spent(period), name: name, cap: Cells.cap(cap)),
      "chips" => [plain("default", gettext_noop("Budget"), [])],
      "form" => form("float", %{"min" => cap |> Decimal.add("0.01") |> Decimal.to_float()}),
      "budget_id" => budget.id,
      "link" => Routes.trust_path(budget: budget.id)
    })
  end

  @doc "Opens the card of `provider`, at its monthly cap; `asked` as `open_budget/2` takes it."
  @spec open_provider(map(), [String.t()]) :: {:ok, Wait.t()} | {:error, term()}
  def open_provider(%{site_id: site_id, name: name} = provider, asked) do
    cap = Spend.ProviderCap.cap(provider)

    open(site_id, :month, asked, %{
      "title" => plain("default", gettext_noop("Raise the cap of {$name}?"), name: name),
      "subject" =>
        plain("default", gettext_noop("{$name}: its cap of {$cap} a month is reached."),
          name: name,
          cap: Cells.cap(cap)
        ),
      "chips" => [plain("default", gettext_noop("Model provider"), [])],
      "form" => form("integer", %{"min" => Decimal.to_integer(cap) + 1, "max" => 100_000}),
      "provider_id" => provider.id,
      "link" => Routes.provider_path(provider.slug, "limits")
    })
  end

  @doc """
  Closes the card that waits for the cap of `id` (a budget's or a provider's: `key` is `"budget_id"`
  or `"provider_id"`), its cap changed elsewhere. One query, one more when a card waits.
  """
  @spec close(String.t(), String.t(), String.t()) :: :ok
  def close(site_id, key, id) do
    Wait
    |> Ash.Query.filter(
      purpose == :cap and state == :open and fragment("? ->> ?", decision, ^key) == ^id
    )
    |> Ash.read!(action: :engine_read, tenant: site_id, authorize?: false, page: false)
    |> Enum.each(fn card ->
      card
      |> Ash.Changeset.for_update(:close, %{}, tenant: site_id, authorize?: false)
      |> Ash.update!()
    end)
  end

  defp open(site_id, period, asked, decision) do
    decision =
      Map.merge(decision, %{
        "kind" => "question",
        "prompt" => plain("default", gettext_noop("Raise the cap, and to how much?"), []),
        "title" => String.slice(decision["title"], 0, 160),
        "body" => plain("default", stops(period), []),
        "next" => [],
        "back_to" => [],
        "may_send_back" => false,
        "on_reject" => "cap",
        "why" =>
          plain(
            "default",
            gettext_noop(
              "Only a person raises a cap. It goes up to the amount you type, never to no limit."
            ),
            []
          ),
        "card_class" => "cap",
        "answered_by" => asked
      })

    Wait
    |> Ash.Changeset.for_create(
      :open_cap,
      %{
        decision: decision,
        title: decision["title"],
        asked: asked,
        until: ends_at(site_id, period),
        remind_at: Helpers.remind_at(DateTime.utc_now(), Cards.get(site_id))
      },
      tenant: site_id,
      authorize?: false
    )
    |> Ash.create()
  end

  defp form(type, bounds) do
    field = %{
      "name" => "cap",
      "label" => plain("default", gettext_noop("The new cap, in US dollars"), []),
      "type" => type,
      "required" => true
    }

    %{"fields" => [Map.merge(field, bounds)]}
  end

  # The first moment after the period, in the site's time zone; the last of its two when the clock
  # goes back over it, and the first after a gap.
  defp ends_at(site_id, period) do
    day = Date.add(Spend.days(site_id, period).last, 1)

    case DateTime.new(day, ~T[00:00:00], Run.List.zone(site_id)) do
      {:ok, at} -> at
      {:ambiguous, _first, at} -> at
      {:gap, _before, at} -> at
      {:error, _unknown_zone} -> DateTime.new!(day, ~T[00:00:00])
    end
    |> DateTime.shift_zone!("Etc/UTC")
  end

  defp spent(:month), do: gettext_noop("{$name}: its budget of {$cap} a month is spent.")
  defp spent(:day), do: gettext_noop("{$name}: its budget of {$cap} a day is spent.")

  defp stops(:month),
    do:
      gettext_noop(
        "Its model calls stop until the cap is raised or the month ends. Runs stopped midway wait and keep their place."
      )

  defp stops(:day),
    do:
      gettext_noop(
        "Its model calls stop until the cap is raised or the day ends. Runs stopped midway wait and keep their place."
      )
end
