# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.CapCardTest do
  @moduledoc """
  The card that asks for a higher cap (#272): a held budget that asks, and a provider at a cap that
  asks, open one card a period, for those who may raise it; an amount above the cap raises it and
  calls go on; no amount, a lower one, an approval with none or a person who may not raise it leave
  it as it was; a reject and the period's end leave the cap; a cap changed elsewhere closes the
  card; a master answers it too, and another site's person never.
  """
  # The stand-in's kinds and the telemetry are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.{Budget, ModelProvider, Scope, Spend, Wait}
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Notify.Notification

  require Ash.Query

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    %{provider: provider} =
      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        prices: %{"stand-in-small" => {"0", "10000"}},
        fallback: false
      )

    %{stand_in: stand_in, provider: provider}
  end

  # A call whose worst case is $1: no price in, 100 tokens out at $10,000 a million.
  defp ask(ctx, attrs \\ %{}),
    do:
      %{
        site_id: ctx.site.id,
        job: "default",
        messages: [%{role: "user", content: "Two words for hello."}],
        max_tokens: 100
      }
      |> Map.merge(attrs)
      |> Call.text()

  defp cards(ctx),
    do:
      Wait
      |> Ash.Query.filter(purpose == :cap)
      |> Ash.read!(action: :engine_read, tenant: ctx.site.id, authorize?: false)

  defp answer(card, cap, actor),
    do: Scope.update(card, :answer, %{answer: %{"answer" => %{"cap" => cap}}}, actor)

  defp budget(ctx, id), do: Ash.get!(Budget, id, tenant: ctx.site.id, authorize?: false)

  defp held!(ctx, opts \\ []) do
    budget = budget!(ctx.site, Keyword.merge([cap: 10, at_limit: :ask], opts))
    usage!(ctx.site, Keyword.merge([cost: "9.50"], Keyword.take(opts, [:workflow_id])))
    budget
  end

  defp refusal({:error, %{errors: [error | _more]}}), do: unmarked(Exception.message(error))

  defp heard(ctx, user, type) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id and type == ^type)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  describe "a budget that asks" do
    test "opens one card a period, and the amount typed raises its cap", ctx do
      budget = held!(ctx)
      for _call <- 1..2, do: assert({:error, "Held: " <> _said} = ask(ctx))

      assert [%{state: :open, card_class: "cap", run_id: nil} = card] = cards(ctx)
      assert card.asked == ["permission:admin:dashboard:automation:*"]
      assert unmarked(card.title) == "Raise the budget of The site?"

      assert unmarked(card.decision["subject"]) ==
               "The site: its budget of $10 a month is spent."

      # The card tells whom it asks, so the notice of a held budget says it to nobody twice.
      assert [_told] = heard(ctx, ctx.admin, "automation:card:new")
      assert [] = heard(ctx, ctx.admin, "automation:budget:held")

      # It waits until the month ends.
      assert Spend.today(ctx.site.id, card.until) ==
               Date.add(Spend.days(ctx.site.id, :month).last, 1)

      assert {:ok, %{state: :answered}} = answer(card, 12.5, ctx.admin)
      raised = budget(ctx, budget.id)
      assert Decimal.equal?(raised.cap, "12.5")
      assert raised.set_by_id == ctx.admin.id

      AI.expect_call(ctx.stand_in, {:text, "Hi", usage: %{in: 10, out: 100}})
      assert {:ok, %{text: "Hi"}} = ask(ctx)
    end

    test "asks whoever set it when they may raise it", ctx do
      held!(ctx, actor: ctx.admin)
      ask(ctx)
      assert [%{asked: ["user:" <> id]}] = cards(ctx)
      assert id == ctx.admin.id
    end

    test "asks a master who set it, and tells them in the bell", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      held!(ctx, actor: master)
      ask(ctx)

      assert [%{asked: ["user:" <> id]}] = cards(ctx)
      assert id == master.id
      assert [_told] = heard(ctx, master, "automation:card:new")
      assert [] = heard(ctx, ctx.admin, "automation:card:new")
    end

    test "no amount, none above the cap, or an approval never raises it", ctx do
      budget = held!(ctx)
      ask(ctx)
      [card] = cards(ctx)

      for cap <- [nil, "", 10, 0, -5, "a lot"],
          do: assert({:error, _} = answer(card, cap, ctx.admin))

      assert refusal(answer(card, 10, ctx.admin)) =~
               "The new cap, in US dollars is at least 10.01."

      for kind <- ["approved", "changes"],
          do:
            assert(
              {:error, _} = Scope.update(card, :answer, %{answer: %{"answer" => kind}}, ctx.admin)
            )

      assert [%{state: :open}] = cards(ctx)
      assert Decimal.equal?(budget(ctx, budget.id).cap, 10)
    end

    test "a reject leaves the cap, and no second card opens in the period", ctx do
      budget = held!(ctx)
      ask(ctx)
      [card] = cards(ctx)

      answer = %{"answer" => "rejected", "reason_kind" => "not_now", "note" => "Next month."}
      assert {:ok, done} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)
      assert done.then_text == "The cap stays as it is"
      assert Decimal.equal?(budget(ctx, budget.id).cap, 10)

      assert {:error, "Held: " <> _said} = ask(ctx)
      assert [%{state: :answered}] = cards(ctx)
    end

    test "a cap changed on its form closes the card, on a form opened before the card too", ctx do
      opened = held!(ctx)
      ask(ctx)
      {:ok, _why} = Scope.update(opened, :change, %{why: "The writers"}, ctx.admin)
      assert [%{state: :open}] = cards(ctx)

      {:ok, _raised} = Scope.update(opened, :change, %{cap: 30}, ctx.admin)
      assert [%{state: :cancelled}] = cards(ctx)
    end

    test "a master answers it, a person of another site or with no right to raise does not",
         ctx do
      budget = held!(ctx)
      ask(ctx)
      [card] = cards(ctx)
      other = automation_site(%{})

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:decision"],
          site_id: ctx.site.id
        )

      for person <- [other.admin, reader],
          do: assert({:error, _refused} = answer(card, 50, person))

      assert Decimal.equal?(budget(ctx, budget.id).cap, 10)

      assert {:ok, _answered} =
               answer(card, 50, create_user_with_permissions!(["admin:dashboard:*"]))

      assert Decimal.equal?(budget(ctx, budget.id).cap, 50)
    end
  end

  describe "a provider that asks" do
    setup ctx do
      provider =
        ModelProvider
        |> Ash.get!(ctx.provider.id, tenant: ctx.site.id, authorize?: false)
        |> Ash.Changeset.for_update(
          :update,
          %{limits: %{"cap" => 5, "at_cap" => "ask"}},
          opts(ctx)
        )
        |> Ash.update!()

      usage!(ctx.site, provider: provider.kind, provider_id: provider.id, cost: "4.50")
      %{provider: provider}
    end

    test "opens one card a month, and the amount typed raises its cap", ctx do
      for _call <- 1..2, do: assert({:error, "Held: " <> _said} = ask(ctx))
      assert [%{asked: ["permission:admin:dashboard:automation:settings"]} = card] = cards(ctx)

      assert unmarked(card.decision["subject"]) ==
               "#{ctx.provider.name}: its cap of $5 a month is reached."

      assert {:error, _not_above} = answer(card, 5, ctx.admin)
      assert {:ok, _answered} = answer(card, 9, ctx.admin)

      provider = Ash.get!(ModelProvider, ctx.provider.id, tenant: ctx.site.id, authorize?: false)
      assert %{"cap" => 9, "at_cap" => "ask"} = provider.limits

      AI.expect_call(ctx.stand_in, {:text, "Hi", usage: %{in: 10, out: 100}})
      assert {:ok, _answer} = ask(ctx)
    end
  end
end
