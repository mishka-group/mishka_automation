# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.TrustBudgetsTest do
  @moduledoc """
  The Budgets part of Trust and budgets (#267, #37): This month is the site's spend of its
  budget, with a bar a day against the daily limit and a row for each budget, each On track, Near
  limit or Held as Spend reads it, kept by kind with the chips; Today and By model read the same
  numbers; New budget and Budget of <name> save with the board's toasts, check the amount range,
  the scope rule and who may raise; other pages open the same form through the address; a master
  on All sites reads every site and picks one site to set a budget; a site admin never reads
  another site's; and a call recorded while the page is open moves its numbers live.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Call.Request
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.{Budget, Meanwhile, ModelProvider, Scope, Spend}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.Prices
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Trust.BudgetForm
  alias MishkaAutomationWeb.Trust.Budgets.{Form, Parts}
  alias MishkaCmsCore.Accounts.AdminSite

  @path "/admin/dashboard/automation/trust"

  setup :serve_localhost!

  setup %{site: site} do
    %{admin: admin, workflow: workflow} = live_workflow(%{"type" => "manual"}, site: site)
    other = create_site!(name: "shop")
    master = create_user_with_permissions!(["admin:dashboard:*"])
    %{admin: admin, workflow: workflow, other: other, master: master}
  end

  defp as(user), do: log_in(build_conn_for_host(), user)

  defp open(user, path \\ @path) do
    {:ok, view, _html} = live(as(user), path)
    settled(view)
  end

  defp texts(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(
      &(&1
        |> LazyHTML.text()
        |> unmarked()
        |> String.replace(~r/\s+/, " ")
        |> String.trim())
    )
  end

  defp text(view, selector), do: view |> texts(selector) |> Enum.join(" ")

  defp attrs(view, selector, name) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute(name)
  end

  defp submit(view, values) do
    view |> form("[id^=trust-budget-form] form") |> render_change(%{"form" => values})
    view |> form("[id^=trust-budget-form] form") |> render_submit(%{"form" => values})
  end

  defp workflow_budget(workflow, amount) do
    %{
      "scope" => "workflow",
      "workflow_ids" => [workflow.id],
      "amount" => amount,
      "period" => "month",
      "warn_at" => "80"
    }
  end

  # A workflow picked in the form's search box, as a person picks it.
  defp pick(view, workflow) do
    view
    |> element("[id^=multi-select-trust-budget-form][id$=-workflow_ids]")
    |> render_hook("relation_toggle", %{
      "filter" => "workflow_ids",
      "id" => workflow.id,
      "label" => workflow.name
    })
  end

  defp field(view, name),
    do: attrs(view, "[id^=trust-budget-form] [name='form[#{name}]']", "value")

  defp window?(view, text), do: has_element?(view, "#trust-budget-window", words(text))

  defp toast(view), do: text(view, "[data-role=gervaz-toast]")

  # What the budget gate is asked before a model call of `workflow_id` that may cost `dollars`.
  defp model_call(ctx, workflow_id, dollars) do
    {:ok, request} =
      Request.builder(%{
        site_id: ctx.site.id,
        workflow_id: workflow_id,
        job: "default",
        messages: [%{role: "user", content: "Two words for hello."}],
        max_tokens: 100
      })

    %{
      kind: :text,
      request: request,
      site_id: ctx.site.id,
      job: "default",
      provider: %ModelProvider{id: Ecto.UUID.generate(), kind: "none", wire: :anthropic},
      model: %{
        model_id: "one",
        price_in: Decimal.new(0),
        price_out: Decimal.new(dollars * 10_000),
        price_cache_write: nil
      },
      effort: nil,
      fallback: nil,
      fall_back: nil,
      stop: nil
    }
  end

  defp ask_delete(view) do
    view
    |> element("[data-testid=trust-budget-row] button[title='Change this budget']")
    |> render_click()

    view |> element("[data-testid=trust-budget-delete]") |> render_click()
  end

  defp cap_cards(ctx),
    do:
      MishkaAutomation.Wait
      |> Ash.Query.filter(purpose == :cap)
      |> Ash.read!(action: :engine_read, tenant: ctx.site.id, authorize?: false)

  defp workflow_budget!(ctx, cap, spent) do
    usage!(ctx.site, workflow_id: ctx.workflow.id, cost: spent)
    budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: cap)
  end

  describe "This month" do
    test "the site's spend of its budget, each day against the daily limit, the rows by state",
         ctx do
      %{workflow: near} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      %{workflow: held} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      workflow_budget!(ctx, 60, "38.20")
      usage!(ctx.site, workflow_id: near.id, cost: "17")
      budget!(ctx.site, scope: :workflow, scope_id: near.id, cap: 20)
      usage!(ctx.site, workflow_id: held.id, cost: "25")
      budget!(ctx.site, scope: :workflow, scope_id: held.id, cap: 25)
      usage!(ctx.other, workflow_id: ctx.workflow.id, cost: "99")
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 100)

      view = open(ctx.admin, @path <> "?tab=budgets")
      spent = Spend.spent(ctx.site.id, :site, :month)
      assert Decimal.equal?(spent, "80.20")

      assert text(view, "[data-testid=trust-budget-spent]") == "$80.20"
      assert text(view, "[data-testid=trust-budget-cap]") == "of $600"
      assert text(view, "[data-testid=trust-budget-projection]") =~ "for $"
      assert text(view, "[data-testid=trust-budget-limit]") == "daily limit $100"

      assert length(texts(view, "[data-testid=trust-budget-day]")) ==
               Date.days_in_month(Date.utc_today())

      assert attrs(view, "[data-testid=trust-budget-day][data-tone=today]", "data-tone") == [
               "today"
             ]

      states =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=trust-budget-row]")
        |> Enum.map(fn row ->
          {row
           |> LazyHTML.query("[data-testid=trust-budget-name]")
           |> LazyHTML.text()
           |> unmarked()
           |> String.trim(),
           row
           |> LazyHTML.query("[data-testid=trust-budget-amount]")
           |> LazyHTML.text()
           |> unmarked()
           |> String.trim(),
           row
           |> LazyHTML.query("[data-testid=trust-budget-state]")
           |> LazyHTML.text()
           |> unmarked()
           |> String.trim()}
        end)
        |> Enum.sort()

      assert {ctx.workflow.name, "$38.20 / $60", "On track"} in states
      assert {near.name, "$17.00 / $20", "Near limit"} in states
      assert {held.name, "$25.00 / $25", "Held"} in states
      assert [_, _, _] = states
    end

    test "the chips keep the rows to one kind; a kind with none says the site still covers it",
         ctx do
      workflow_budget!(ctx, 60, "1")
      budget!(ctx.site, scope: :project, scope_id: ctx.workflow.project_id, cap: 200)

      view = open(ctx.admin)
      assert length(texts(view, "[data-testid=trust-budget-row]")) == 2

      view |> element("[data-testid=trust-budget-chip-project]") |> render_click()
      settled(view)
      assert attrs(view, "[data-testid=trust-budget-row]", "data-kind") == ["project"]

      view |> element("[data-testid=trust-budget-chip-person]") |> render_click()
      settled(view)
      assert text(view, "[data-testid=trust-budget-empty]") =~ "No budget of this kind"

      assert text(view, "[data-testid=trust-budget-empty]") =~
               "The site budget still covers everything."
    end

    test "a budget that stops a call while the page is open shows Held, with no reload", ctx do
      workflow_budget!(ctx, 10, "7")
      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      views = Enum.map([ctx.admin, ctx.master], &open/1)

      for view <- views do
        assert attrs(view, "[data-testid=trust-budget-row]", "data-state") == ["on_track"]
      end

      Phoenix.PubSub.subscribe(
        MishkaCmsCore.PubSub,
        "automation:budget:#{ctx.site.id}:changed"
      )

      assert {:reply, :halt, %{stop: "Held: " <> _budget}} =
               ctx |> model_call(ctx.workflow.id, 5) |> BudgetGate.call()

      assert_receive %Phoenix.Socket.Broadcast{event: _told}

      for view <- views do
        settled(view)
        assert attrs(view, "[data-testid=trust-budget-row]", "data-state") == ["held"]
        assert text(view, "[data-testid=trust-budget-state]") == "Held"
      end
    end

    test "a row says how many runs wait for room in it, live, for a site admin and a master",
         ctx do
      %{id: id} = workflow_budget!(ctx, 10, "10")

      [first | _more] =
        for number <- 1..3 do
          run =
            Ash.Seed.seed!(MishkaAutomation.Run, %{
              site_id: ctx.site.id,
              workflow_id: ctx.workflow.id,
              number: 900 + number,
              state: :waiting
            })

          Ash.Seed.seed!(MishkaAutomation.Wait, %{
            site_id: ctx.site.id,
            run_id: run.id,
            step_id: "ask",
            kind: :timer,
            purpose: :budget,
            state: if(number == 3, do: :answered, else: :open),
            key: "held-#{number}",
            held_by_id: id,
            held_amount: Decimal.new(1)
          })
        end

      :ok = AdminSite.keep(ctx.master, ctx.site.id)

      views = Enum.map([ctx.admin, ctx.master], &open/1)

      for view <- views,
          do: assert(text(view, "[data-testid=trust-budget-state]") == "Held · 2 runs wait")

      [topic] = MishkaAutomation.Topics.cards(ctx.site.id)
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

      first
      |> Ash.Changeset.for_update(:release, %{}, tenant: ctx.site.id, authorize?: false)
      |> Ash.update!()

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic}

      for view <- views do
        settled(view)
        assert text(view, "[data-testid=trust-budget-state]") == "Held · 1 run waits"
      end
    end

    test "a call recorded while the page is open moves the month and its row, with no reload",
         ctx do
      workflow_budget!(ctx, 60, "10")
      view = open(ctx.admin)
      assert text(view, "[data-testid=trust-budget-spent]") == "$10.00"

      follow_spend(ctx.site)
      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "5")
      assert_spend(ctx.site)
      settled(view)

      assert text(view, "[data-testid=trust-budget-spent]") == "$15.00"
      assert text(view, "[data-testid=trust-budget-amount]") == "$15.00 / $60"
    end
  end

  describe "a model with no known price" do
    test "is never shown as free, and each view says what no budget can count", ctx do
      call = [provider: "nobody", model: "unknown-model", workflow_id: ctx.workflow.id]
      for _call <- 1..2, do: usage!(ctx.site, [run_id: Ecto.UUID.generate()] ++ call)
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 20)
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 60)

      for user <- [ctx.admin, ctx.master] do
        if is_nil(user.site_id), do: MishkaCmsCore.Accounts.AdminSite.keep(user, ctx.site.id)
        view = open(user, @path <> "?tab=budgets")

        told =
          "2 calls have no full cost (their model has no known price, or they were cut), so a budget cannot count them all."

        assert text(view, "[data-testid=trust-budget-spent]") == "no price"
        assert text(view, "[data-testid=trust-budget-projection]") =~ "cannot be projected"
        assert text(view, "[data-testid=trust-budget-uncounted]") =~ told
        assert text(view, "[data-testid=trust-budget-amount]") == "no price / $60"
        assert text(view, "[data-testid=trust-budget-row-uncounted]") == told

        assert [tip] = attrs(view, "[data-testid=trust-budget-day][data-tone^=today]", "title")
        assert unmarked(tip) == "Today, so far: no price"

        uncounted = "Calls whose cost is not known do not count towards the budget."

        [_day, month] =
          Budget
          |> Ash.Query.filter(scope == :site)
          |> Ash.Query.sort(period: :asc)
          |> Ash.read!(tenant: ctx.site.id, authorize?: false)

        form = open(user, Form.path(budget: month.id))

        assert window?(
                 form,
                 "It has counted nothing so far this month: the price of its calls is not known. " <>
                   uncounted
               )

        assert window?(form, "Model and tool spend. From 1 to 5,000 US dollars. " <> uncounted)
        refute window?(form, "An amount under")

        view |> element("[data-testid=trust-budget-view-today]") |> render_click()
        settled(view)
        assert text(view, "[data-testid=trust-today-spent]") == "no price"
        assert text(view, "[data-testid=trust-budget-uncounted]") =~ told
        assert text(view, "[data-testid=trust-today-none]") =~ "No price is known"

        view |> element("[data-testid=trust-budget-view-model]") |> render_click()
        settled(view)
        [row | _rest] = texts(view, "[data-testid=trust-model]")
        assert row =~ "2 calls" and row =~ "no price" and row =~ "—"
        refute row =~ "$0" or row =~ "0%"

        view |> element("[data-testid=trust-model]:first-child") |> render_click()
        settled(view)
        assert text(view, "[data-testid=trust-model-none]") =~ "no full price in the price list"
      end
    end

    test "beside a priced one the amount says it is the least, and a free one stays $0.00",
         ctx do
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 60)
      usage!(ctx.site, provider: "local", model: "mine", cost: "0", workflow_id: ctx.workflow.id)
      view = open(ctx.admin, @path <> "?tab=budgets")
      assert text(view, "[data-testid=trust-budget-amount]") == "$0.00 / $60"
      refute has_element?(view, "[data-testid=trust-budget-uncounted]")
      refute has_element?(view, "[data-testid=trust-budget-row-uncounted]")

      usage!(ctx.site, cost: "3", workflow_id: ctx.workflow.id)
      usage!(ctx.site, provider: "nobody", model: "unknown", workflow_id: ctx.workflow.id)
      view = open(ctx.admin, @path <> "?tab=budgets")
      assert text(view, "[data-testid=trust-budget-amount]") == "$3.00+ / $60"
      assert text(view, "[data-testid=trust-budget-spent]") == "$3.00+"
      assert text(view, "[data-testid=trust-budget-uncounted]") =~ "1 call has no full cost"
    end
  end

  describe "a model with every price typed" do
    test "counts a call's cached tokens in full: its amounts, its budget and By model agree",
         ctx do
      usage = %{in: 100_000, out: 100_000, cache_read: 400_000, cache_write: 200_000}
      stand_in = AI.stand_in!([{:text, "Hi", usage: usage}])

      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        models: ["stand-in-small"],
        prices: %{
          "stand-in-small" => %{
            price_in: 5,
            price_out: 20,
            price_cache_read: "0.5",
            price_cache_write: 10
          }
        }
      )

      # 0.50 in, 2.00 out, 0.20 read from the cache and 2.00 written to it.
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 60)

      assert {:ok, %{usage: %{cost_from: :price_list} = said}} =
               Call.text(%{
                 site_id: ctx.site.id,
                 workflow_id: ctx.workflow.id,
                 job: "default",
                 messages: [%{role: "user", content: "Two words for hello."}],
                 max_tokens: 100
               })

      assert_in_delta said.cost, 4.7, 1.0e-9
      assert %{tokens_in: 100_000, cache_read: 400_000, cache_write: 200_000} = said

      for user <- [ctx.admin, ctx.master] do
        if is_nil(user.site_id), do: MishkaCmsCore.Accounts.AdminSite.keep(user, ctx.site.id)
        view = open(user, @path <> "?tab=budgets")
        assert text(view, "[data-testid=trust-budget-spent]") == "$4.70"
        assert text(view, "[data-testid=trust-budget-amount]") == "$4.70 / $60"
        refute has_element?(view, "[data-testid=trust-budget-uncounted]")

        view |> element("[data-testid=trust-budget-view-model]") |> render_click()
        settled(view)
        [row | _rest] = texts(view, "[data-testid=trust-model]")
        assert row =~ "stand-in-small" and row =~ "1 call" and row =~ "$4.70" and row =~ "100%"
        refute row =~ "+"
      end
    end
  end

  describe "the price list" do
    @note "[data-testid=trust-prices]"
    @again "[data-testid=trust-prices-again]"

    setup do
      on_exit(fn -> MishkaCmsCore.Settings.put(Prices.key(), %{}) end)
      ago = DateTime.utc_now() |> DateTime.add(-1, :hour) |> DateTime.to_iso8601()
      {:ok, _kept} = MishkaCmsCore.Settings.put(Prices.key(), %{"failed_at" => ago})
      :ok
    end

    defp list_answers(status) do
      stub_net(fn conn ->
        list = %{"openai" => %{"models" => %{"gpt-4o-mini" => %{"cost" => %{"input" => 1.5}}}}}
        conn |> Plug.Conn.put_status(status) |> Req.Test.json(list)
      end)
    end

    for who <- [:admin, :master] do
      test "a failed refresh says so with its date in By model, and Try again refreshes it: #{who}",
           ctx do
        list_answers(200)
        view = open(ctx[unquote(who)], @path <> "?view=model")
        assert text(view, @note) =~ "The price list could not be refreshed ("
        assert text(view, @note) =~ "the prices this version came with"

        view |> element(@again) |> render_click()
        settled(view)
        refute has_element?(view, @note)
        assert toast(view) =~ "The price list is up to date."
      end
    end

    @tag :capture_log
    test "a try that fails too keeps the note; a model's drawer has it as well", ctx do
      usage!(ctx.site, provider: "openai", model: "gpt-4o-mini", cost: "2")
      list_answers(500)
      view = open(ctx.admin, @path <> "?view=model")

      view
      |> element("[data-testid=trust-model][data-key='model:openai::gpt-4o-mini']")
      |> render_click()

      settled(view)
      assert has_element?(view, "[data-testid=trust-model-prices]")

      assert has_element?(
               view,
               "#trust-model-drawer [data-testid=trust-model-open]",
               "Models and prices"
             )

      agents = MishkaAutomationWeb.Routes.agents_path()
      assert has_element?(view, "[data-testid=trust-models-agents][href='#{agents}']")

      view |> element(@again) |> render_click()
      settled(view)
      assert has_element?(view, @note)
      assert toast(view) =~ "The price list could not be refreshed. Try again later."
    end

    test "an open page follows the refresh of the day", ctx do
      list_answers(200)
      view = open(ctx.admin, @path <> "?view=model")
      assert has_element?(view, @note)
      Prices.refresh()
      render(view)
      refute has_element?(view, @note)
    end
  end

  describe "Today and By model" do
    test "Today is today's spend of the daily limit with where it went; By model by model",
         ctx do
      usage!(ctx.site,
        workflow_id: ctx.workflow.id,
        run_id: Ecto.UUID.generate(),
        provider: "anthropic",
        model: "claude-haiku-4-5",
        cost: "14.20"
      )

      budget!(ctx.site, period: :day, cap: 20)
      view = open(ctx.admin)

      view |> element("[data-testid=trust-budget-view-today]") |> render_click()
      settled(view)
      assert text(view, "[data-testid=trust-today-spent]") == "$14.20"
      assert text(view, "[data-testid=trust-today-cap]") == "of $20.00"
      assert text(view, "[data-testid=trust-today-note]") =~ "71% of the daily limit, with"
      assert length(texts(view, "[data-testid=trust-today-hour]")) == 24
      assert text(view, "[data-testid=trust-today-spender]") =~ ctx.workflow.name
      assert text(view, "[data-testid=trust-today-spender]") =~ "1 run"

      view |> element("[data-testid=trust-budget-view-model]") |> render_click()
      settled(view)
      [row | _rest] = texts(view, "[data-testid=trust-model]")
      assert row =~ "1 call" and row =~ "100%" and row =~ "$14.20"

      view |> element("[data-testid=trust-model]:first-child") |> render_click()
      settled(view)
      assert has_element?(view, "#trust-model-drawer [data-testid=trust-model-projects]")
    end

    test "a model says the jobs it does, those it is the fallback of, or both" do
      note = fn jobs, fallback_of ->
        part = %{
          key: {:model, "none", nil, "one"},
          kind: :model,
          provider: "none",
          model: "one",
          jobs: jobs,
          fallback_of: fallback_of,
          cost: Decimal.new(1),
          calls: 1,
          unpriced_calls: 0,
          share: 100.0
        }

        [row] = Parts.model_rows(%{parts: [part]})
        unmarked(row.note)
      end

      assert note.(["writing"], []) == "Writing"
      assert note.([], ["default"]) == "The fallback of Default"

      assert note.(["writing"], ["judge", "default"]) ==
               "Writing · the fallback of Default, Judge"

      assert note.([], []) == "No job uses it now"
    end
  end

  describe "New budget" do
    test "saves a workflow's budget with the board's toast", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      assert window?(view, "New budget")
      pick(view, ctx.workflow)
      submit(view, workflow_budget(ctx.workflow, "35"))

      assert toast(view) =~ "A budget of $35.00 a month is set for #{ctx.workflow.name}."
      settled(view)
      assert text(view, "[data-testid=trust-budget-amount]") == "$0.00 / $35"
    end

    test "what the budget is for is no change alone; an amount is, and closing asks first",
         ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      form = form(view, "[id^=trust-budget-form] form")

      render_change(form, %{"form" => %{"scope" => "site"}})
      render_click(view, "close_window", %{"id" => "trust-budget-window"})
      refute has_element?(view, "[data-role=gervaz-question]")

      view |> element("[data-testid=trust-budget-new]") |> render_click()
      render_change(form, %{"form" => %{"scope" => "site", "amount" => "40"}})
      render_click(view, "close_window", %{"id" => "trust-budget-window"})
      assert has_element?(view, "[data-role=gervaz-question]", "Discard your changes?")
    end

    test "asks before it replaces a budget somebody set, each time that one is another", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      pick(view, ctx.workflow)
      hers = budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 30)
      cap = fn -> Ash.reload!(hers, tenant: ctx.site.id, authorize?: false).cap end

      submit(view, workflow_budget(ctx.workflow, "50"))

      assert window?(
               view,
               "There is a budget already for #{ctx.workflow.name} ($30.00 a month). Save again to replace it with this one."
             )

      assert Decimal.equal?(cap.(), 30)

      Scope.update(hers, :change, %{cap: 40}, ctx.master)
      submit(view, workflow_budget(ctx.workflow, "50"))
      assert window?(view, "($40.00 a month)")
      assert Decimal.equal?(cap.(), 40)

      submit(view, workflow_budget(ctx.workflow, "50"))

      assert toast(view) =~
               "There was a budget for #{ctx.workflow.name} already. It is $50.00 now."

      assert has_element?(view, "[data-role=gervaz-toast][data-tone=info]")
      assert Decimal.equal?(cap.(), 50)
    end

    test "names the budgets it would replace, the first ones by name, and saves none of them",
         ctx do
      workflows =
        for index <- 1..7 do
          workflow =
            create_workflow!(%{name: "Digest #{index}", project_id: ctx.workflow.project_id},
              actor: ctx.admin,
              tenant: ctx.site.id
            )

          if index != 7,
            do: budget!(ctx.site, scope: :workflow, scope_id: workflow.id, period: :day, cap: 3)

          workflow
        end

      values = %{
        scope: :workflow,
        workflow_ids: Enum.map(workflows, & &1.id),
        amount: 10,
        period: :day
      }

      save = fn values ->
        BudgetForm
        |> Ash.Changeset.for_create(:save, values, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.create()
      end

      assert {:error, %{errors: [error]}} = save.(values)

      assert unmarked(error.message) ==
               "There are budgets already for Digest 1 ($3.00 a day), Digest 2 ($3.00 a day), Digest 3 ($3.00 a day), Digest 4 ($3.00 a day), Digest 5 ($3.00 a day), and 1 more. Save again to replace them with this one."

      caps = fn ->
        Budget
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> Enum.map(&Decimal.to_integer(&1.cap))
      end

      assert caps.() == List.duplicate(3, 6)

      assert {:ok, {:ask, _sentence, there}} = Meanwhile.now(error)
      assert {:ok, %{count: 7}} = values |> Map.put(:opened, Meanwhile.opened(there)) |> save.()
      assert caps.() == List.duplicate(10, 7)
    end

    test "a save elsewhere is told over what is typed and followed where nothing is", ctx do
      budget = budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 30)

      other =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      [typing, idle] =
        for _tab <- 1..2 do
          view = open(ctx.admin, Form.path(budget: budget.id))
          assert field(view, "amount") == ["30"]
          view
        end

      typing
      |> form("[id^=trust-budget-form] form", %{"form" => %{"per_loop" => "4"}})
      |> render_change()

      {:ok, _budget} = Scope.update(budget, :change, %{cap: 40}, other)

      for view <- [typing, idle], do: settled(view)

      assert text(typing, "[data-testid=trust-budget-saved-by]") =~
               MishkaAutomation.People.display(other) <> " saved this while you had it open."

      assert field(typing, "amount") == ["30"]
      assert field(typing, "per_loop") == ["4"]
      assert field(idle, "amount") == ["40"]
      refute has_element?(idle, "[data-testid=trust-budget-saved-by]")

      submit(typing, %{"per_loop" => "4"})
      kept = Ash.reload!(budget, tenant: ctx.site.id, authorize?: false)
      assert {Decimal.to_integer(kept.cap), kept.per_loop} == {40, 4}
    end

    test "what happens at the amount, what one run and one loop may use, and why are kept", ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)

      for user <- [ctx.admin, ctx.master] do
        view = open(user)
        view |> element("[data-testid=trust-budget-site-change]") |> render_click()
        scope = if window?(view, "New budget"), do: %{"scope" => "site"}, else: %{}

        submit(
          view,
          Map.merge(scope, %{
            "amount" => "90",
            "at_limit" => "ask",
            "per_run" => "0.25",
            "per_loop" => "4",
            "why" => "The release week"
          })
        )

        assert toast(view) =~ "$90.00 a month."

        assert [%{at_limit: :ask, per_loop: 4, why: "The release week"} = budget] =
                 Ash.read!(Budget, tenant: ctx.site.id, authorize?: false)

        assert Decimal.equal?(budget.per_run, "0.25")
        assert budget.set_by_id == user.id

        settled(view)
        view |> element("[data-testid=trust-budget-site-change]") |> render_click()
        assert window?(view, "Its last change: The release week")
        assert field(view, "per_run") == ["0.25"]
        assert field(view, "per_loop") == ["4"]
        assert field(view, "why") in [[], [""]]

        submit(view, %{"amount" => "80", "per_run" => "", "per_loop" => ""})

        assert [%{per_run: nil, per_loop: nil, why: nil, at_limit: :ask}] =
                 Ash.read!(Budget, tenant: ctx.site.id, authorize?: false)

        settled(view)
        view |> element("[data-testid=trust-budget-site-change]") |> render_click()
        assert field(view, "per_run") in [[], [""]]
        assert field(view, "per_loop") in [[], [""]]
      end
    end

    test "a new budget starts with $0.50 a run and 12 times a loop, each within its range", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      assert field(view, "per_run") == ["0.50"]
      assert field(view, "per_loop") == ["12"]

      html =
        submit(view, %{
          "scope" => "site",
          "amount" => "10",
          "per_run" => "51",
          "per_loop" => "101"
        })

      assert unmarked(html) =~ "At most 50 USD."
      assert unmarked(html) =~ "At most 100 times."
      assert Budget |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
    end

    test "the amount's range and the scope's pick are checked; nothing is saved", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()

      html = submit(view, %{"scope" => "workflow", "amount" => "0", "period" => "month"})
      assert unmarked(html) =~ "At least 1 USD."
      assert unmarked(html) =~ "Pick a workflow."
      assert unmarked(html) =~ "2 fields need a look. Nothing was saved."

      html =
        submit(view, %{
          "scope" => "project",
          "amount" => "5001",
          "period" => "month"
        })

      assert unmarked(html) =~ "At most 5000 USD."
      assert unmarked(html) =~ "Pick a project."
      assert Budget |> Ash.read!(tenant: ctx.site.id, authorize?: false) == []
    end

    test "the site budget is set from Change the site budget, then changed with its toast", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-site-change]") |> render_click()

      submit(view, %{"scope" => "site", "amount" => "700", "period" => "month", "warn_at" => "80"})

      assert toast(view) =~ "The site budget is $700.00 a month."
      settled(view)
      assert text(view, "[data-testid=trust-budget-cap]") == "of $700"

      view |> element("[data-testid=trust-budget-site-change]") |> render_click()
      assert window?(view, "Budget of The site")
      submit(view, %{"amount" => "750", "warn_at" => "80"})
      assert toast(view) =~ "The budget of the site is $750.00 a month."
    end
  end

  describe "Budget of <name>" do
    test "a row opens its budget; raising a held one lifts its hold", ctx do
      budget = workflow_budget!(ctx, 25, "25")
      view = open(ctx.admin)

      view
      |> element("[data-testid=trust-budget-row] button[title='Change this budget']")
      |> render_click()

      assert window?(view, "Budget of #{ctx.workflow.name}")
      assert window?(view, "It has spent $25.00 so far this month.")

      submit(view, %{"amount" => "40", "warn_at" => "80"})
      assert toast(view) =~ "#{ctx.workflow.name} has $40.00 now. Its budget hold is lifted."
      settled(view)
      assert attrs(view, "[data-testid=trust-budget-row]", "data-state") == ["on_track"]

      assert Decimal.equal?(
               Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false).cap,
               40
             )
    end

    test "a person who may not raise a budget is told who may, and nothing changes", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      budget = budget!(ctx.site, scope: :person, scope_id: owner.id, cap: 40)

      view = open(owner, Form.path(budget: budget.id))
      submit(view, %{"amount" => "80", "warn_at" => "80"})

      assert unmarked(render(view)) =~
               "A budget is raised only by the owner of the level above it"

      assert Decimal.equal?(
               Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false).cap,
               40
             )

      Ash.Changeset.for_update(budget, :change, %{per_run: 1}, tenant: ctx.site.id)
      |> Ash.update!(authorize?: false)

      view = open(owner, Form.path(budget: budget.id))
      submit(view, %{"amount" => "20", "per_run" => ""})

      assert unmarked(render(view)) =~
               "A budget is raised only by the owner of the level above it"

      submit(view, %{"amount" => "20", "per_run" => "0.50", "per_loop" => "3"})
      assert toast(view) =~ "The budget of"

      assert Decimal.equal?(
               Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false).cap,
               20
             )
    end

    test "a workflow's day and month budgets say which is which, each name whole on a phone",
         ctx do
      workflow_budget!(ctx, 25, "2")
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, period: :day, cap: 5)
      view = open(ctx.admin)

      assert Enum.sort(texts(view, "[data-testid=trust-budget-period]")) == ["a day", "a month"]

      for class <- attrs(view, "[data-testid=trust-budget-name]", "class"),
          do: assert(class =~ "max-[640px]:whitespace-normal")
    end

    test "the page says that Budget is switched off, while it is open too, and opens its page",
         ctx do
      off = "[data-testid=trust-budget-off]"
      on_exit(fn -> MishkaCmsCore.Settings.put(Installed.off_key(), %{}) end)
      view = open(ctx.admin)
      refute has_element?(view, off)

      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Installed.budget(), false, "Not now")
      assert text(view, off) =~ "Budget is switched off for this site"

      assert attrs(view, off <> " a", "href") == [
               MishkaAutomationWeb.Routes.plugin_path(Installed.budget())
             ]

      refute has_element?(open(ctx.master), off)
      {:ok, _off} = Installed.set(ctx.master, nil, Installed.budget(), false, "Not now")
      assert text(open(ctx.master), off) =~ "Budget is switched off for every site"

      {:ok, _on} = Installed.set(ctx.admin, ctx.site.id, Installed.budget(), true)
      refute has_element?(view, off)
    end

    test "a team of bots is not offered until teams have rows", ctx do
      view = open(ctx.admin, Form.path(:new))
      assert has_element?(view, "[id^=trust-budget-form] [data-value=person]")
      refute has_element?(view, "[id^=trust-budget-form] [data-value=team]")
      assert has_element?(view, "[role=radiogroup].grid-cols-1", "A person")
    end

    test "Delete this budget asks first, says what still limits its calls, and closes its card",
         ctx do
      workflow_budget!(ctx, 25, "25")

      Budget
      |> Ash.read_first!(tenant: ctx.site.id, authorize?: false)
      |> Ash.Changeset.for_update(:change, %{at_limit: :ask}, opts(ctx))
      |> Ash.update!()

      assert [%{state: :open}] = cap_cards(ctx)
      view = open(ctx.admin)
      ask_delete(view)

      assert text(view, "[role=alertdialog]") =~
               "Delete the budget of #{ctx.workflow.name}? No other budget covers its model calls, so nothing limits what they spend. The runs that wait for room in it go on."

      assert Ash.count!(Budget, tenant: ctx.site.id, authorize?: false) == 1
      render_click(view, "question_confirm", %{})
      assert toast(view) =~ "The budget of #{ctx.workflow.name} is deleted."
      settled(view)
      assert texts(view, "[data-testid=trust-budget-row]") == []
      refute has_element?(view, "#trust-budget-window [id^=trust-budget-form]")
      assert Ash.count!(Budget, tenant: ctx.site.id, authorize?: false) == 0
      assert [%{state: :cancelled}] = cap_cards(ctx)
    end

    test "a master on All sites deletes a budget too; the others that hold are named", ctx do
      project = budget!(ctx.site, scope: :project, scope_id: ctx.workflow.project_id, cap: 40)
      budget!(ctx.site, cap: 300)
      budget = workflow_budget!(ctx, 25, "2")
      view = open(ctx.master, Form.path(budget: budget.id))
      view |> element("[data-testid=trust-budget-delete]") |> render_click()

      assert text(view, "[role=alertdialog]") =~ "Its model calls are still held by"
      assert text(view, "[role=alertdialog]") =~ "this project's budget of the month"
      assert text(view, "[role=alertdialog]") =~ "the site's budget of the month"

      render_click(view, "question_confirm", %{})
      assert toast(view) =~ "is deleted."

      left = Ash.read!(Budget, tenant: ctx.site.id, authorize?: false)
      assert project.id in Enum.map(left, & &1.id)
      refute budget.id in Enum.map(left, & &1.id)
    end

    test "a person never deletes the budget they are held to", ctx do
      owner =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      budget = budget!(ctx.site, scope: :person, scope_id: owner.id, cap: 40)
      view = open(owner, Form.path(budget: budget.id))
      view |> element("[data-testid=trust-budget-delete]") |> render_click()
      render_click(view, "question_confirm", %{})
      assert toast(view) =~ "A budget is deleted only by the owner of the level above it"
      assert Ash.get!(Budget, budget.id, tenant: ctx.site.id, authorize?: false)
    end

    test "a site admin never opens another site's budget", ctx do
      there = budget!(ctx.other, cap: 300)
      view = open(ctx.admin, Form.path(budget: there.id))
      refute has_element?(view, "#trust-budget-window [id^=trust-budget-form]")
      assert toast(view) =~ "This budget is not here any more."
    end
  end

  describe "One workflow's Budget card" do
    defp trust(user, ctx) do
      view = open(user, MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id, "trust"))
      render_async(view)
      view
    end

    test "says what its month budget allows, for a site admin and a master", ctx do
      budget!(ctx.site,
        scope: :workflow,
        scope_id: ctx.workflow.id,
        cap: 20,
        per_run: Decimal.new("0.50"),
        at_limit: :hold,
        warn_at: 70
      )

      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "5.00")
      projected = Decimal.new("5.00") |> Spend.projection(Spend.today(ctx.site.id))

      for user <- [ctx.admin, ctx.master] do
        card = trust(user, ctx)
        assert text(card, "[data-testid=trust-budget-used]") == "$5.00"
        assert text(card, "[data-testid=trust-budget-of]") == "of $20.00 this month"
        assert has_element?(card, ~s([data-testid=trust-budget-bar] div[style="width: 25.0%"]))
        assert text(card, "[data-testid=trust-budget-run]") == "For one run, at most$0.50"

        assert text(card, "[data-testid=trust-budget-reached]") ==
                 "When it is reachedStop and tell the owner"

        assert text(card, "[data-testid=trust-budget-projected]") ==
                 "Projected for the month#{MishkaAutomation.Spend.Page.money(projected)}"

        assert text(card, "[data-testid=trust-budget-warn]") == "Warn the owner at70%"
        refute has_element?(card, "[data-testid=trust-budget-uncounted]")
      end
    end

    test "with only a day budget shows that one against today's spend, on both tabs", ctx do
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, period: :day, cap: 2)
      today = Spend.today(ctx.site.id)
      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "0.50")

      if today.day > 1,
        do:
          usage!(ctx.site,
            workflow_id: ctx.workflow.id,
            cost: "4.00",
            day: Date.beginning_of_month(today)
          )

      month = if today.day > 1, do: Decimal.new("4.50"), else: Decimal.new("0.50")
      projected = month |> Spend.projection(today) |> Spend.Page.money()

      for user <- [ctx.admin, ctx.master] do
        card = trust(user, ctx)
        assert text(card, "[data-testid=trust-budget-used]") == "$0.50"
        assert text(card, "[data-testid=trust-budget-of]") == "of $2.00 today"
        assert has_element?(card, ~s([data-testid=trust-budget-bar] div[style="width: 25.0%"]))

        assert text(card, "[data-testid=trust-budget-projected]") ==
                 "Projected for the month#{projected}"

        overview = open(user, MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id))
        render_async(overview)
        assert text(overview, "[data-testid=fact-budget]") == "Budget today $0.50 of $2.00"
      end

      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 20)

      {{:ok, of}, asked} =
        queries(fn -> Spend.Page.workflow_month(ctx.workflow, ctx.admin) end)

      assert [_, _] = asked

      assert of.period == :month and Decimal.equal?(of.cap, 20) and
               Decimal.equal?(of.spent, month)
    end

    test "with no budget says so, and one that cannot count a model says that", ctx do
      usage!(ctx.site, workflow_id: ctx.workflow.id, provider: "nobody", model: "unknown")
      card = trust(ctx.admin, ctx)
      assert text(card, "[data-testid=trust-budget-used]") == "no price"
      assert text(card, "[data-testid=trust-budget-of]") == "this month, no budget set"
      assert text(card, "[data-testid=trust-budget-projected]") == "Projected for the monthn/a"
      refute has_element?(card, "[data-testid=trust-budget-run]")

      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 20)

      {{:ok, _month}, asked} =
        queries(fn -> Spend.Page.workflow_month(ctx.workflow, ctx.admin) end)

      assert [_, _] = asked

      assert ctx.admin |> trust(ctx) |> text("[data-testid=trust-budget-uncounted]") =~
               "a budget cannot count it all"
    end
  end

  describe "other pages open the same form" do
    test "One workflow's Trust tab and a person's Usage this month link to it", ctx do
      workflow_page =
        open(ctx.admin, MishkaAutomationWeb.Routes.workflow_path(ctx.workflow.id, "trust"))

      assert has_element?(
               workflow_page,
               ~s([data-testid=trust-change-budget][href="#{Form.path(workflows: [ctx.workflow.id])}"])
             )

      person_page = open(ctx.admin, MishkaAutomationWeb.Routes.person_path(ctx.admin.id))

      assert has_element?(
               person_page,
               ~s([data-testid=person-usage-change][href="#{Form.path(person: ctx.admin.id)}"])
             )
    end

    test "Workflows' selection bar names its workflows, a person page its person", ctx do
      view = open(ctx.admin, Form.path(workflows: [ctx.workflow.id]))
      assert window?(view, "New budget")
      assert window?(view, ctx.workflow.name)

      person =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      view = open(ctx.admin, Form.path(person: person.id))
      assert window?(view, "From 0 to 5,000 US dollars.")

      submit(view, %{
        "scope" => "person",
        "person_id" => person.id,
        "amount" => "12",
        "period" => "month",
        "warn_at" => "80"
      })

      assert toast(view) =~ "A budget of $12.00 a month is set for"
    end
  end

  describe "a master" do
    test "on All sites reads every site together, and picks one site to set a budget", ctx do
      usage!(ctx.site, cost: "2")
      usage!(ctx.other, cost: "3")
      view = open(ctx.master)
      assert has_element?(view, "[data-testid=trust-budget-every-site]")
      refute has_element?(view, "[data-testid=trust-budget-site-change]")

      view |> element("[data-testid=trust-budget-new]") |> render_click()
      html = submit(view, %{"scope" => "site", "amount" => "10", "period" => "month"})
      assert unmarked(html) =~ "Pick a site."

      :ok = AdminSite.keep(ctx.master, ctx.other.id)
      view = open(ctx.master)
      assert text(view, "[data-testid=trust-budget-spent]") == "$3.00"
      view |> element("[data-testid=trust-budget-site-change]") |> render_click()
      submit(view, %{"scope" => "site", "amount" => "90", "period" => "month", "warn_at" => "80"})
      assert toast(view) =~ "The site budget is $90.00 a month."

      assert [%{cap: cap}] =
               Budget
               |> Ash.Query.filter(scope == :site)
               |> Ash.read!(tenant: ctx.other.id, authorize?: false)

      assert Decimal.equal?(cap, 90)
    end
  end

  # The Chrome check of #267: each finding, for a site admin and for a master with the site picked.
  describe "the Chrome check" do
    setup ctx do
      :ok = AdminSite.keep(ctx.master, ctx.site.id)
      :ok
    end

    defp readers(ctx), do: [ctx.admin, ctx.master]

    test "Where it went today lists a workflow that spent cents", ctx do
      usage!(ctx.site, workflow_id: ctx.workflow.id, run_id: Ecto.UUID.generate(), cost: "0.30")

      for user <- readers(ctx) do
        view = open(user, @path <> "?view=today")
        assert text(view, "[data-testid=trust-today-spender]") =~ ctx.workflow.name
        assert text(view, "[data-testid=trust-today-spender]") =~ "$0.30"
      end
    end

    test "By model names the provider of each line on one site, and its drawer opens", ctx do
      haiku = [provider: "anthropic", model: "claude-haiku-4-5"]

      for {name, cost} <- [{"Work account", "3"}, {"Home account", "2"}] do
        provider =
          [kind: "anthropic", name: name, actor: ctx.admin, tenant: ctx.site.id]
          |> MishkaAutomation.Dev.Generator.model_provider()
          |> MishkaAutomation.Dev.Generator.generate()

        usage!(ctx.site, [provider_id: provider.id, cost: cost] ++ haiku)
      end

      view = open(ctx.admin, @path <> "?view=model")
      rows = texts(view, "[data-testid=trust-model]")
      assert [work] = Enum.filter(rows, &(&1 =~ "Work account · No job uses it now"))
      assert [home] = Enum.filter(rows, &(&1 =~ "Home account · No job uses it now"))
      assert work =~ "$3.00" and home =~ "$2.00"

      view |> element("[data-testid=trust-model]", "Home account") |> render_click()
      settled(view)
      assert text(view, "#trust-model-drawer [data-testid=trust-model-rest]") =~ "$2.00"
    end

    test "Show offers no chip for teams, which can have no budget", ctx do
      view = open(ctx.admin)
      assert has_element?(view, "[data-testid=trust-budget-chips]", "Projects")
      refute has_element?(view, "[data-testid=trust-budget-chips]", "Teams")
    end

    test "By model shows Knowledge as a row of its own, never in a model's", ctx do
      usage!(ctx.site, provider: "openai", model: "gpt-4o-mini", cost: "3")

      usage!(ctx.site,
        kind: :knowledge,
        job: "knowledge.embed",
        provider: "openai",
        model: "text-embedding-3-small",
        cost: "1"
      )

      for user <- readers(ctx) do
        view = open(user, @path <> "?view=model")
        rows = texts(view, "[data-testid=trust-model]")
        assert [model] = Enum.filter(rows, &(&1 =~ "$3.00"))
        refute model =~ "Knowledge"
        assert [knowledge] = Enum.filter(rows, &(&1 =~ "Knowledge"))
        assert knowledge =~ "Embedding its notes and ranking its hits"
        assert knowledge =~ "1 call" and knowledge =~ "25%" and knowledge =~ "$1.00"
        refute Enum.any?(rows, &(&1 =~ "text-embedding"))

        view |> element("[data-testid=trust-model]", "Knowledge") |> render_click()
        settled(view)
        assert has_element?(view, "#trust-model-drawer [data-testid=trust-model-projects]")
      end
    end

    test "New budget from By model still says the site's own budget and what it leaves", ctx do
      usage!(ctx.site, cost: "10")
      budget!(ctx.site, cap: 600)

      for user <- readers(ctx) do
        view = open(user, @path <> "?view=model")
        view |> element("[data-testid=trust-budget-new]") |> render_click()
        assert window?(view, "The site has $590.00 left this month. From 1 to 5,000 US dollars.")

        view
        |> form("[id^=trust-budget-form] form")
        |> render_change(%{"form" => %{"scope" => "site"}})

        assert window?(view, "It is $600.00 a month now. Saving here asks before it replaces it.")
        refute window?(view, "It has none yet")
      end
    end

    test "a master on All sites is told no site's numbers until a site is picked", ctx do
      usage!(ctx.site, cost: "10")
      usage!(ctx.other, cost: "50")
      budget!(ctx.site, cap: 600)
      budget!(ctx.other, cap: 200)
      :ok = AdminSite.keep(ctx.master, "all")

      view = open(ctx.master)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      refute window?(view, "left this month")

      view
      |> form("[id^=trust-budget-form] form")
      |> render_change(%{"form" => %{"scope" => "site"}})

      refute window?(view, "a month now")
      refute window?(view, "It has none yet")

      view
      |> element("[id^=search-select-trust-budget-form][id$=-site_id]")
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => ctx.other.id,
        "label" => ctx.other.name
      })

      assert window?(view, "The site has $150.00 left this month.")
      assert window?(view, "everything on #{ctx.other.name}. It is $200.00 a month now.")
    end

    test "the banner counts the flagged fields; a huge amount is over the most", ctx do
      for user <- readers(ctx) do
        view = open(user)
        view |> element("[data-testid=trust-budget-new]") |> render_click()

        html = submit(view, %{"scope" => "workflow", "amount" => "", "period" => "month"})
        assert unmarked(html) =~ "2 fields need a look. Nothing was saved."

        pick(view, ctx.workflow)

        html =
          submit(view, %{
            "scope" => "workflow",
            "workflow_ids" => [ctx.workflow.id],
            "amount" => "99999999999999999999999",
            "period" => "month"
          })

        assert unmarked(html) =~ "At most 5000 USD."
        refute unmarked(html) =~ "must be a number"
        assert unmarked(html) =~ "One field needs a look. Nothing was saved."
      end
    end

    test "an amount that is no number is refused in one sentence, and so is an empty one", ctx do
      refused = fn amount ->
        assert {:error, %{errors: errors}} =
                 BudgetForm
                 |> Ash.Changeset.for_create(
                   :save,
                   %{scope: :site, amount: amount, period: :month},
                   actor: ctx.admin,
                   tenant: ctx.site.id
                 )
                 |> Ash.create()

        errors
      end

      assert [%{field: :amount, message: typed}] = refused.("10abc")
      refute typed == "This is needed."
      assert [%{field: :amount, message: "This is needed."}] = refused.("")
    end

    test "the workflows' error is drawn under their label, over the chips", ctx do
      ids = for _index <- 0..BudgetForm.most(), do: Ecto.UUID.generate()

      assert {:error, %{errors: [%{field: :workflow_ids} = error]}} =
               BudgetForm
               |> Ash.Changeset.for_create(
                 :save,
                 %{scope: :workflow, workflow_ids: ids, amount: 10, period: :month},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.create()

      assert unmarked(error.message) == "At most 50 workflows at once."

      view = open(ctx.admin)
      view |> element("[data-testid=trust-budget-new]") |> render_click()
      submit(view, %{"scope" => "workflow", "amount" => "10", "period" => "month"})

      [wrapper] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(
          "[id^=trust-budget-form] div:has(> [data-invalid] [id^=multi-select-][id$=-workflow_ids])"
        )
        |> Enum.to_list()

      assert wrapper |> LazyHTML.text() |> unmarked() =~ "Pick a workflow."
      [class] = LazyHTML.attribute(wrapper, "class")
      assert class =~ "[&>label]:order-[-2]" and class =~ "[&>[data-invalid]+div]:order-[-1]"
    end

    test "Change the budget opens the budget a workflow or a person has", ctx do
      person =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 30)
      budget!(ctx.site, scope: :person, scope_id: person.id, period: :day, cap: 4)
      budget!(ctx.site, scope: :person, scope_id: person.id, cap: 40)

      for user <- readers(ctx) do
        view = open(user, Form.path(workflows: [ctx.workflow.id]))
        assert window?(view, "Budget of #{ctx.workflow.name}")
        refute window?(view, "New budget")

        view = open(user, Form.path(person: person.id))
        assert window?(view, "Budget of")
        refute window?(view, "New budget")
        assert window?(view, "so far this month")
      end

      %{workflow: fresh} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      assert window?(open(ctx.admin, Form.path(workflows: [fresh.id])), "New budget")
    end

    test "the workflow picker says which workflows have a budget already", ctx do
      %{workflow: fresh} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 30)

      for user <- readers(ctx) do
        view = open(user)
        view |> element("[data-testid=trust-budget-new]") |> render_click()

        view
        |> element("[id^=multi-select-trust-budget-form][id$=-workflow_ids]")
        |> render_hook("relation_focus", %{"filter" => "workflow_ids"})

        options =
          texts(view, "[id^=multi-select-trust-budget-form][id$=-workflow_ids] [role=option]")

        assert Enum.any?(options, &(&1 =~ ctx.workflow.name and &1 =~ "has a budget"))
        assert Enum.any?(options, &(&1 =~ fresh.name and not (&1 =~ "has a budget")))
      end
    end

    test "a budget row names its site only on All sites", ctx do
      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 30)

      for user <- readers(ctx) do
        refute has_element?(
                 open(user),
                 "[data-testid=trust-budget-row] [data-testid=trust-budget-site]"
               )
      end

      :ok = AdminSite.keep(ctx.master, "all")

      assert has_element?(
               open(ctx.master),
               "[data-testid=trust-budget-row] [data-testid=trust-budget-site]",
               ctx.site.name
             )
    end

    test "today and the hours past the daily limit are rose, purple only while under", ctx do
      budget!(ctx.site, period: :day, cap: 20)
      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "12")

      for user <- readers(ctx) do
        view = open(user)

        assert attrs(view, "[data-testid=trust-budget-day][data-tone~=today]", "data-tone") == [
                 "today"
               ]

        assert attrs(view, "[data-testid=trust-budget-day][data-tone=today]", "class") |> hd() =~
                 "bg-[#5b57d6]"
      end

      usage!(ctx.site, workflow_id: ctx.workflow.id, cost: "15")

      for user <- readers(ctx) do
        view = open(user)
        [class] = attrs(view, "[data-testid=trust-budget-day][data-tone~=today]", "class")
        assert class =~ "bg-[#c8546d]" and not (class =~ "bg-[#5b57d6]")

        view = open(user, @path <> "?view=today")
        [class] = attrs(view, "[data-testid=trust-today-hour][data-tone~=now]", "class")
        assert class =~ "bg-[#c8546d]"

        assert attrs(view, "[data-testid=trust-today-hour][data-tone~=now]", "data-tone") == [
                 "now over"
               ]
      end
    end
  end

  describe "another extension's block" do
    test "shows under Budgets with the page's context", ctx do
      :ok =
        plug_in(
          MishkaCmsCoreWeb.Live.Admin.PageParts.event(),
          MishkaAutomation.Test.Hooks.TrustBlocks
        )

      view = open(ctx.admin)

      assert has_element?(
               view,
               "[data-testid=trust-blocks] [data-testid=test-carbon-block]",
               "Carbon for #{ctx.site.id}"
             )
    end

    test "draws nothing when no extension adds one", ctx do
      refute has_element?(open(ctx.admin), "[data-testid=trust-blocks]")
    end
  end
end
