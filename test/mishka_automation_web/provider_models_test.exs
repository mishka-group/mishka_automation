# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ProviderModelsTest do
  @moduledoc """
  One model provider's Models and Limits tabs (#265): each model's calls today from the usage rows
  (one query, live on the site's spend), "Add a model" (the plugin's list with a search and pages,
  a model by its id, tested alone and the window told how its test ended), "Use it for a job"
  (the judge and the writer never on one model), a model's prices corrected in its drawer, and
  the limits as developer options with the provider's defaults. A provider's first key adds only
  its plugin's current models. As a site admin, as a master on the site they picked, and refused
  for another site's provider.
  """
  # The stand-in kind is plugged in on a global event, and serve_localhost!/1 caches the site.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend

  require Ash.Query
  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Model, ModelProvider}
  alias MishkaAutomation.Settings.{ProviderKeys, ProviderLimitsForm, Providers}
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Test.{AI, AIStandIn, Leaving}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup :serve_localhost!

  setup %{site: site} do
    AI.plug_stand_in()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    %{
      admin: admin,
      opts: opts,
      site_conn: log_in(build_conn_for_host(), admin),
      anthropic: model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)
    }
  end

  defp open(conn, slug, tab \\ "models") do
    {:ok, view, _html} = live(conn, Routes.provider_path(slug, tab))
    render_async(view)
    view
  end

  defp text(view, selector),
    do:
      view
      |> element(selector)
      |> render()
      |> String.replace(~r/<[^>]*>/, "")
      |> unmarked()
      |> String.split()
      |> Enum.join(" ")

  defp calls(view, model_id),
    do: text(view, ~s([data-model="#{model_id}"] [data-testid=provider-model-calls])) |> last()

  defp conn_of(ctx, :site_admin), do: ctx.site_conn

  defp conn_of(ctx, :master) do
    master = create_admin("master266@example.com")
    :ok = AdminSite.keep(master, ctx.site.id)
    log_in(build_conn_for_host(), master)
  end

  defp find_model(view, words),
    do: view |> form("#provider-models-search-form") |> render_change(%{"q" => words})

  # The ids of the models drawn, in order.
  defp shown(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=provider-model]")
    |> LazyHTML.attribute("data-model")
    |> Enum.join(" ")
  end

  defp last(words), do: words |> String.split() |> List.last()

  defp reread(record, site),
    do: Ash.get!(record.__struct__, record.id, authorize?: false, tenant: site.id)

  defp chips(view),
    do:
      view
      |> element("#provider-model-drawer")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-role=gervaz-panel-chip]")
      |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.trim()))

  defp local_slug(site),
    do: site.id |> Providers.list() |> Enum.find(&(&1.kind == "local")) |> Map.fetch!(:id)

  # The browser is told to focus the line `id`, which is on the page.
  defp assert_focus(view, id) do
    assert has_element?(view, "##{id}[tabindex='-1']")
    assert after_submit(view, id) == [["focus", %{"to" => "##{id}"}]]
  end

  defp run_jobs, do: Oban.drain_queue(queue: :automation)

  defp stand_in!(ctx, models \\ ["stand-in-small"]) do
    stand_in = AI.stand_in!([])

    stand_in
    |> AI.provider!(
      actor: ctx.admin,
      tenant: ctx.site.id,
      kind: :stand_in,
      models: models,
      prices: %{"stand-in-small" => {Decimal.new("1"), Decimal.new("5")}}
    )
    |> Map.put(:stand_in, stand_in)
  end

  describe "the Models tab" do
    test "each model's calls today come from the usage rows, in one query, and follow a new call",
         ctx do
      today = MishkaAutomation.Spend.today(ctx.site.id)

      for _call <- 1..3,
          do: usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", day: today)

      # Yesterday, another kind and another site are not today's calls of this provider.
      usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", day: Date.add(today, -1))
      usage!(ctx.site, provider: "openai", model: "claude-opus-5-5", day: today)
      usage!(create_site!(), provider: "anthropic", model: "claude-opus-5-5", day: today)

      ids = Enum.map(Providers.find(ctx.site.id, "anthropic").models, & &1.id)

      own = SpendPage.own(ctx.site.id, ctx.anthropic.provider, ids)

      {counted, sources} =
        MishkaAutomation.Test.Case.queries(fn ->
          SpendPage.model_calls(ctx.site.id, own, ids, ctx.admin)
        end)

      assert sources == ["mishka_automation_usage_days"]
      assert counted == %{"claude-opus-5-5" => 3, "claude-sonnet-5-5" => 0}

      view = open(ctx.site_conn, "anthropic")
      refute has_element?(view, "[data-testid=provider-models] [data-sample]")
      assert calls(view, "claude-opus-5-5") == "3"
      assert calls(view, "claude-sonnet-5-5") == "0"

      usage!(ctx.site, provider: "anthropic", model: "claude-sonnet-5-5", day: today)
      settled(view)
      assert calls(view, "claude-sonnet-5-5") == "1"
    end

    test "shows 20 models and then one page more on Show more models", ctx do
      %{provider: gateway} = model_provider!("openai_compatible", [], ctx.opts)

      for n <- 1..23 do
        ctx.opts
        |> Keyword.merge(
          provider_id: gateway.id,
          model_id: "gateway-model-#{n}",
          added_by_hand?: true
        )
        |> MishkaAutomation.Dev.Generator.model()
        |> MishkaAutomation.Dev.Generator.generate()
      end

      view = open(ctx.site_conn, gateway.slug)
      assert view |> render() |> String.split(~s(data-testid="provider-model")) |> length() == 21
      view |> element("[data-testid=provider-models-more]") |> render_click()
      assert view |> render() |> String.split(~s(data-testid="provider-model")) |> length() == 24
      refute has_element?(view, "[data-testid=provider-models-more]")
    end

    for person <- [:site_admin, :master] do
      test "as a #{person}: a search finds a model past the first 20, by its name or its id",
           ctx do
        %{provider: gateway} = model_provider!("openai_compatible", [], ctx.opts)

        for n <- 1..45 do
          ctx.opts
          |> Keyword.merge(
            provider_id: gateway.id,
            model_id: "gateway-model-#{n}",
            name: (n == 44 && "Careful Writer") || "Gateway #{n}",
            added_by_hand?: true
          )
          |> MishkaAutomation.Dev.Generator.model()
          |> MishkaAutomation.Dev.Generator.generate()
        end

        view = ctx |> conn_of(unquote(person)) |> open(gateway.slug)
        refute shown(view) =~ "gateway-model-44"

        {_html, sources} =
          MishkaAutomation.Test.Memory.queries_anywhere(fn -> find_model(view, "careful") end)

        assert sources == []
        assert shown(view) == "gateway-model-44"
        find_model(view, "MODEL-44")
        assert shown(view) == "gateway-model-44"

        # The switch of a model found keeps the text and the rows.
        view |> element("[data-testid=provider-model-switch-gateway-model-44]") |> render_click()
        render_submit(view, "question_confirm", %{})
        settled(view)
        assert has_element?(view, "[data-testid=provider-model][data-off=true]")
        assert has_element?(view, "#provider-models-q[value='MODEL-44']")
        assert shown(view) == "gateway-model-44"

        # More than a page found: the rest a page at a time, from the first page again.
        find_model(view, "gateway")
        assert length(String.split(shown(view))) == 20
        view |> element("[data-testid=provider-models-more]") |> render_click()
        view |> element("[data-testid=provider-models-more]") |> render_click()
        assert length(String.split(shown(view))) == 45
        refute has_element?(view, "[data-testid=provider-models-more]")

        find_model(view, "no-such-model")
        assert shown(view) == ""
        none = text(view, "[data-testid=provider-models-none]")
        assert none =~ "No model matches"
        assert none =~ "&quot;no-such-model&quot; in its name or its id"
        assert none =~ "&quot;Add a model by its id&quot;"
        view |> element("[data-testid=provider-models-clear]") |> render_click()
        assert length(String.split(shown(view))) == 20
        refute has_element?(view, "#provider-models-q[value]")
      end
    end

    test "a provider with a page of models or less has no search", ctx do
      view = open(ctx.site_conn, "anthropic")
      refute has_element?(view, "[data-testid=provider-models-search]")
    end

    test "a model's second line is its id and what it is good at; one added by hand says so",
         ctx do
      ctx.opts
      |> Keyword.merge(
        provider_id: ctx.anthropic.provider.id,
        model_id: "claude-new",
        added_by_hand?: true
      )
      |> MishkaAutomation.Dev.Generator.model()
      |> MishkaAutomation.Dev.Generator.generate()

      view = open(ctx.site_conn, "anthropic")
      opened = "[data-testid=provider-model-open-"
      assert text(view, opened <> "claude-opus-5-5]") =~ "claude-opus-5-5 · Strong and careful"
      assert text(view, opened <> "claude-new]") =~ "claude-new · Added by hand"
    end

    test "a failed conformance test says its day as the board writes one", ctx do
      Ash.Seed.update!(
        ctx.anthropic.provider,
        %{last_test: %{"outcome" => "failed", "ended_at" => "2026-11-09T08:00:00.000000Z"}},
        tenant: ctx.site.id
      )

      view = open(ctx.site_conn, "anthropic", "overview")
      assert unmarked(render(view)) =~ "Did not pass on Nov 9"
    end

    test "turning a model off asks in the board's words", ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-switch-claude-opus-5-5]") |> render_click()
      assert unmarked(render(view)) =~ "Turn off Claude Opus 5.5?"
    end

    test "a hosted model with no known price says so; only one at your address runs on your hardware",
         ctx do
      for {kind, id} <- [{"anthropic", ctx.anthropic.provider.id}, {"local", nil}] do
        provider_id = id || model_provider!(kind, [], ctx.opts).provider.id

        ctx.opts
        |> Keyword.merge(
          provider_id: provider_id,
          model_id: "unpriced-1",
          added_by_hand?: true,
          price_in: nil,
          price_out: nil
        )
        |> MishkaAutomation.Dev.Generator.model()
        |> MishkaAutomation.Dev.Generator.generate()
      end

      view = open(ctx.site_conn, "anthropic")
      assert text(view, "[data-model=unpriced-1]") =~ "price not known"
      refute text(view, "[data-testid=provider-models]") =~ "your own hardware"
      assert text(view, "[data-model=claude-opus-5-5]") =~ "$4 in · $20 out"

      view = open(ctx.site_conn, local_slug(ctx.site))
      assert text(view, "[data-model=unpriced-1]") =~ "your own hardware"
    end

    test "with no model: the empty state in the board's words, Add a key when not connected",
         ctx do
      view = open(ctx.site_conn, "google")

      assert text(view, "[data-testid=provider-models-empty]") =~
               "Its models are listed here after it is connected and tested."

      assert has_element?(view, "[data-testid=provider-models-empty] button", "Add a key")

      model_provider!("openai", [], ctx.opts)
      view = open(ctx.site_conn, "openai")

      assert text(view, "[data-testid=provider-models-empty]") =~
               "The first check lists its models here."

      refute has_element?(view, "[data-testid=provider-models-empty] button")
    end
  end

  describe "Add a model" do
    test "lists the plugin's models it has not added, current ones first, with a search", ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()
      settled(view)

      catalog = text(view, "[data-testid=provider-catalog]")
      assert catalog =~ "claude-haiku-5-5"
      refute catalog =~ "claude-opus-5-5 "

      assert has_element?(
               view,
               "[data-testid=provider-catalog] [data-testid=provider-catalog-model]",
               "current"
             )

      {rows, sources} =
        MishkaAutomation.Test.Case.queries(fn ->
          Providers.catalog_of(ctx.site.id, "anthropic", "haiku")
        end)

      assert Enum.count_until(sources, 3) <= 2
      assert rows != [] and Enum.all?(rows, &(&1.id =~ "haiku"))
      assert [%{current?: true} | _rest] = Providers.catalog_of(ctx.site.id, "anthropic", nil)
      assert Providers.catalog_of(ctx.site.id, "anthropic", "no-such-model") == []
    end

    test "with every listed model added, it says so and offers no Clear filters", ctx do
      for model <- Providers.catalog_of(ctx.site.id, "anthropic", nil) do
        ctx.opts
        |> Keyword.merge(provider_id: ctx.anthropic.provider.id, model_id: model.id)
        |> MishkaAutomation.Dev.Generator.model()
        |> MishkaAutomation.Dev.Generator.generate()
      end

      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()
      settled(view)
      catalog = "[data-testid=provider-catalog]"
      assert text(view, catalog) =~ "Every model its plugin lists is added."
      refute text(view, catalog) =~ "No model matches"
      refute has_element?(view, catalog <> " button", "Clear filters")

      view |> form(catalog <> " form") |> render_change(%{"q" => "no-such-model"})
      settled(view)
      assert text(view, catalog) =~ "No model matches"
    end

    test "Add and test it on a listed model adds it and tests that model alone", ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()

      send(view.pid, {:row_action, "provider_catalog_add", %{"id" => "claude-haiku-5-5"}})
      settled(view)

      assert has_element?(view, "[data-testid=provider-model-open-claude-haiku-5-5]")
      assert has_element?(view, "[data-testid=provider-model-testing]", "Running the test…")

      provider = reread(ctx.anthropic.provider, ctx.site)

      haiku =
        Enum.find(Providers.find(ctx.site.id, "anthropic").models, &(&1.id == "claude-haiku-5-5"))

      assert provider.testing_models == [haiku.key]
      assert %ModelProvider{testing_at: %DateTime{}} = provider

      # The same model twice is one sentence, and nothing more is added.
      send(view.pid, {:row_action, "provider_catalog_add", %{"id" => "claude-haiku-5-5"}})

      assert unmarked(render(settled(view))) =~
               "The test is still running. It takes a few seconds."

      assert length(Providers.find(ctx.site.id, "anthropic").models) == 3
    end

    test "a model by its id is tested alone; a pass closes the window with the board's toast",
         ctx do
      %{provider: provider, stand_in: stand_in} = stand_in!(ctx)
      view = open(ctx.site_conn, provider.slug)
      view |> element("[data-testid=provider-add-model]") |> render_click()

      view
      |> form("#provider-model-1-form")
      |> render_submit(%{"form" => %{"model_id" => "stand-in-new", "name" => "Stand-in new"}})

      settled(view)

      assert has_element?(
               view,
               "[data-testid=provider-model-save][disabled]",
               "Running the test…"
             )

      AIStandIn.add!(stand_in, AI.conformance_turns(reread(provider, ctx.site), "stand-in-new"))
      assert %{success: 1} = run_jobs()

      html = unmarked(render(settled(view)))
      assert html =~ "&quot;Stand-in new&quot; passed the conformance test. A job can use it now."
      refute has_element?(view, "[data-testid=provider-model-testing]")

      [added] =
        Model
        |> Ash.Query.filter(model_id == "stand-in-new")
        |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert added.conformance_at
      assert added.added_by_hand?
      # The model that was there before was not tested again.
      assert reread(provider, ctx.site).testing_models == nil
    end

    test "a model that does not pass keeps what was typed, and the reason takes the focus", ctx do
      %{provider: provider, stand_in: stand_in} = stand_in!(ctx)
      view = open(ctx.site_conn, provider.slug)
      view |> element("[data-testid=provider-add-model]") |> render_click()

      typed = %{
        "model_id" => "stand-in-new",
        "name" => "Stand-in new",
        "price_in" => "2",
        "price_out" => "3",
        "price_cache_read" => "0.2",
        "price_cache_write" => "2.5"
      }

      view |> form("#provider-model-1-form") |> render_submit(%{"form" => typed})
      settled(view)
      assert_focus(view, "provider-model-testing")

      # The provider knows no model with this id, so each check of the test is told so.
      checks = provider |> reread(ctx.site) |> AI.conformance_turns("stand-in-new") |> length()
      AIStandIn.add!(stand_in, List.duplicate({:status, 404}, checks))
      run_jobs()

      assert unmarked(render(settled(view))) =~
               "&quot;Stand-in new&quot; is added but did not pass the conformance test"

      assert_focus(view, "provider-model-refused")

      for {name, value} <- typed do
        assert has_element?(
                 view,
                 ~s(#provider-model-window input[name="form[#{name}]"][value="#{value}"])
               )
      end
    end

    test "Add and test it again after a failed test tests that model again, with what is typed now",
         ctx do
      %{provider: provider, stand_in: stand_in} = stand_in!(ctx)
      view = open(ctx.site_conn, provider.slug)
      view |> element("[data-testid=provider-add-model]") |> render_click()
      typed = %{"model_id" => "stand-in-new", "name" => "Stand-in new", "price_in" => "2"}
      view |> form("#provider-model-1-form") |> render_submit(%{"form" => typed})
      settled(view)
      checks = provider |> reread(ctx.site) |> AI.conformance_turns("stand-in-new") |> length()
      AIStandIn.add!(stand_in, List.duplicate({:status, 404}, checks))
      run_jobs()
      settled(view)
      Agent.update(stand_in.state, fn _left -> [] end)

      view
      |> form("#provider-model-2-form")
      |> render_submit(%{"form" => %{"name" => "Stand-in newer", "price_in" => ""}})

      refute unmarked(render(settled(view))) =~ "This model is already listed."
      assert has_element?(view, "[data-testid=provider-model-testing]", "Running the test…")
      refute has_element?(view, "[data-testid=provider-model-refused]")

      AIStandIn.add!(stand_in, AI.conformance_turns(reread(provider, ctx.site), "stand-in-new"))
      assert %{success: 1} = run_jobs()

      assert unmarked(render(settled(view))) =~
               "&quot;Stand-in newer&quot; passed the conformance test. A job can use it now."

      assert [%Model{name: "Stand-in newer", price_in: nil, conformance_at: %DateTime{}}] =
               Model
               |> Ash.Query.filter(model_id == "stand-in-new")
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    test "a model picked from the list whose test failed is tried again by the window's button",
         ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()
      send(view.pid, {:row_action, "provider_catalog_add", %{"id" => "claude-haiku-5-5"}})
      settled(view)
      again = "#provider-model-window form[id$='-form'][id^='provider-model-']"

      assert has_element?(
               view,
               again <> ~s( input[name="form[model_id]"][value=claude-haiku-5-5])
             )

      # Another test is running still, so the window says so and tests nothing.
      assert view |> form(again) |> render_submit() |> unmarked() =~
               "The test is still running. It takes a few seconds."
    end

    test "the window opens on the list of models, the drawer on what the model can do", ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()
      assert has_element?(view, "#provider-model-window-body [data-panel-focus] input[type=text]")

      view |> element("[data-testid=provider-model-open-claude-opus-5-5]") |> render_click()
      top = "#provider-model-drawer-body [data-panel-focus]"
      assert has_element?(view, top <> " [tabindex='-1']", "Tool calls")
      refute has_element?(view, top <> " input")
      assert has_element?(view, "#provider-model-drawer form[id^=provider-price-]")

      # With no list above it, the window opens on the form.
      %{provider: provider} = stand_in!(ctx)
      view = open(ctx.site_conn, provider.slug)
      refute has_element?(view, "#provider-model-window-body [data-panel-focus]")
    end

    test "edge input: blank, spaces, a duplicate and a price out of range are refused in words",
         ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()

      submit = fn values ->
        view |> form("#provider-model-1-form") |> render_submit(%{"form" => values}) |> unmarked()
      end

      assert submit.(%{"model_id" => "  "}) =~ "Type the model&#39;s id."

      assert submit.(%{"model_id" => "a b"}) =~
               "A model id has letters, digits, dots, dashes, slashes or colons, 3 to 80 characters."

      assert submit.(%{"model_id" => "claude-opus-5-5"}) =~ "This model is already listed."

      assert submit.(%{"model_id" => "claude-new", "price_out" => "-1"}) =~
               "A price from 0 to 1,000 dollars is needed."

      assert length(Providers.find(ctx.site.id, "anthropic").models) == 2
    end
  end

  describe "Use it for a job" do
    test "opens on the model, saves the job with its effort and says so", ctx do
      opus = ctx.anthropic.models["claude-opus-5-5"]
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-use-claude-opus-5-5]") |> render_click()

      assert unmarked(render(view)) =~ "Use &quot;#{opus.name}&quot; for a job"
      assert unmarked(render(view)) =~ "Every step with that job follows from its next run."

      # The effort is the board's one row of four.
      efforts = "#provider-job-window [data-role=gervaz-segmented-control].flex label"

      for effort <- ~w(low medium high max),
          do: assert(has_element?(view, efforts, effort))

      view |> form("#provider-job-1-form") |> render_change(%{"form" => %{"effort" => "3"}})
      Leaving.assert_close_asks(view, "provider-job-window")

      view
      |> form("#provider-job-1-form")
      |> render_submit(%{"form" => %{"job" => "writing", "effort" => "3"}})

      assert unmarked(render(settled(view))) =~
               "The job &quot;Writing&quot; uses #{opus.name} now."

      writing =
        Enum.find(Providers.jobs(ctx.site.id, Providers.list(ctx.site.id)), &(&1.id == "writing"))

      assert {writing.model, writing.effort} == {opus.id, 3}
    end

    test "the judge and the writer never share a model; the reason is said and nothing saved",
         ctx do
      %{"claude-opus-5-5" => opus} = ctx.anthropic.models

      {:ok, _saved} =
        Providers.save_jobs(ctx.admin, ctx.site.id, %{
          "writing" => %{"model" => opus.id, "effort" => "2", "fallback" => "stop"}
        })

      assert {:error, "The job Writing uses this model. The judge must use another one."} =
               Providers.use_for_job(ctx.admin, ctx.site.id, "judge", opus.id, 2)

      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-use-claude-opus-5-5]") |> render_click()

      html =
        view
        |> form("#provider-job-1-form")
        |> render_submit(%{"form" => %{"job" => "judge", "effort" => "2"}})
        |> unmarked()

      assert html =~ "The job Writing uses this model. The judge must use another one."

      judge =
        Enum.find(Providers.jobs(ctx.site.id, Providers.list(ctx.site.id)), &(&1.id == "judge"))

      refute judge.model == opus.id
    end

    test "a model turned off is told to be turned on first", ctx do
      provider = Providers.find(ctx.site.id, "anthropic")
      {:ok, _off} = Providers.switch_model(ctx.admin, provider, "claude-opus-5-5", false)

      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-use-claude-opus-5-5]") |> render_click()
      assert unmarked(render(settled(view))) =~ "Turn the model on first."
    end
  end

  describe "a model's drawer" do
    test "draws what it can do, its calls and checks, and corrects its prices", ctx do
      usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5")
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-open-claude-opus-5-5]") |> render_click()

      drawer = text(view, "[data-testid=provider-model-drawer]")
      assert drawer =~ "Tool calls"
      assert drawer =~ "Calls today 1"
      refute drawer =~ "sample"

      view
      |> form("[data-testid=provider-model-drawer] form[id^=provider-price-]")
      |> render_submit(%{"form" => %{"price_in" => "4", "price_out" => "20"}})

      settled(view)
      opus = reread(ctx.anthropic.models["claude-opus-5-5"], ctx.site)
      assert {Decimal.to_string(opus.price_in), Decimal.to_string(opus.price_out)} == {"4", "20"}
    end

    test "its prices stand two in a row, and a model with nothing it is good at has one chip",
         ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-open-claude-opus-5-5]") |> render_click()

      # Three hidden fields come first in the form's two columns; the drawer gives them no place.
      assert has_element?(
               view,
               "#provider-model-drawer-body[class*='gervaz-hidden-field']" <>
                 " .grid > div > [data-role=gervaz-hidden-field]:only-child"
             )

      assert ["On", "Strong and careful"] = chips(view)

      model_provider!("openai", ~w(gpt-5.5), ctx.opts)
      view = open(ctx.site_conn, "openai")
      view |> element("[data-testid='provider-model-open-gpt-5.5']") |> render_click()
      assert ["On"] = chips(view)
    end

    for person <- [:site_admin, :master] do
      test "as a #{person}: the prices for cached tokens are typed, kept, shown and emptied",
           ctx do
        view = ctx |> conn_of(unquote(person)) |> open("anthropic")
        view |> element("[data-testid=provider-model-open-claude-opus-5-5]") |> render_click()
        price_form = "[data-testid=provider-model-drawer] form[id^=provider-price-]"
        {:ok, %{cost: listed}} = LLMDB.model(:anthropic, "claude-opus-5-5")

        drawer = text(view, "[data-testid=provider-model-drawer]")
        read = MishkaAutomationWeb.Settings.CatalogCells.dollars(listed.cache_read)
        written = MishkaAutomationWeb.Settings.CatalogCells.dollars(listed.cache_write)
        assert drawer =~ "Price for 1M cached tokens in " <> read
        assert drawer =~ "Price for 1M tokens written to the cache " <> written

        assert drawer =~
                 "USD, 0 to 1,000. Empty: the listed price, else the price for tokens in."

        assert drawer =~
                 "USD, 0 to 1,000. Empty: the listed price. With none, an amount keeps its &quot;+&quot; when a call writes to the cache."

        for {field, typed} <- [{"price_cache_read", "-1"}, {"price_cache_write", "1001"}] do
          view |> form(price_form) |> render_submit(%{"form" => %{field => typed}})
          cell = ~s|#{price_form} .grid > div:has(input[name="form[#{field}]"])|
          said = "A price from 0 to 1,000 dollars is needed."
          assert has_element?(view, cell, said)

          assert text(view, "[data-testid=provider-model-drawer]")
                 |> String.split(said)
                 |> length() == 2

          assert %{price_cache_read: nil, price_cache_write: nil} =
                   reread(ctx.anthropic.models["claude-opus-5-5"], ctx.site)

          view |> form(price_form) |> render_change(%{"form" => %{field => ""}})
        end

        view
        |> form(price_form)
        |> render_submit(%{"form" => %{"price_cache_read" => "0.25", "price_cache_write" => "7"}})

        settled(view)
        drawer = text(view, "[data-testid=provider-model-drawer]")
        assert drawer =~ "Price for 1M cached tokens in $0.25"
        assert drawer =~ "Price for 1M tokens written to the cache $7"
        saved = reread(ctx.anthropic.models["claude-opus-5-5"], ctx.site)

        assert {Decimal.to_string(saved.price_cache_read),
                Decimal.to_string(saved.price_cache_write)} ==
                 {"0.25", "7"}

        view
        |> form(price_form)
        |> render_submit(%{"form" => %{"price_cache_read" => "", "price_cache_write" => ""}})

        settled(view)

        assert %{price_cache_read: nil, price_cache_write: nil} =
                 reread(ctx.anthropic.models["claude-opus-5-5"], ctx.site)

        assert text(view, "[data-testid=provider-model-drawer]") =~
                 "Price for 1M cached tokens in " <> read
      end

      test "as a #{person}: a model is added with its prices for cached tokens", ctx do
        %{provider: provider} = stand_in!(ctx)
        view = ctx |> conn_of(unquote(person)) |> open(provider.slug)
        view |> element("[data-testid=provider-add-model]") |> render_click()

        typed = %{
          "model_id" => "stand-in-new",
          "name" => "Stand-in new",
          "price_in" => "2",
          "price_cache_read" => "0.2",
          "price_cache_write" => "2.5"
        }

        for {field, wrong} <- [{"price_cache_read", "1000.01"}, {"price_cache_write", "-0.1"}] do
          html =
            view
            |> form("#provider-model-1-form")
            |> render_submit(%{"form" => Map.put(typed, field, wrong)})

          assert unmarked(html) =~ "A price from 0 to 1,000 dollars is needed."
        end

        view |> form("#provider-model-1-form") |> render_submit(%{"form" => typed})
        settled(view)

        assert [%Model{} = model] =
                 Model
                 |> Ash.Query.filter(model_id == "stand-in-new")
                 |> Ash.read!(authorize?: false, tenant: ctx.site.id)

        assert Decimal.equal?(model.price_cache_read, "0.2")
        assert Decimal.equal?(model.price_cache_write, "2.5")
      end
    end

    test "Escape and Back ask over a typed price, and a save asks nothing", ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-open-claude-opus-5-5]") |> render_click()
      price_form = "[data-testid=provider-model-drawer] form[id^=provider-price-]"
      type = &(view |> form(price_form) |> render_change(%{"form" => %{"price_in" => &1}}))
      refute Leaving.armed?(view)

      type.("7")
      view |> form(price_form) |> render_submit()
      settled(view)
      refute Leaving.armed?(view)

      type.("8")
      Leaving.assert_close_asks(view, "provider-model-drawer")
      typed = price_form <> ~s( input[name="form[price_in]"][value="8"])
      Leaving.assert_window_held(view, Routes.overview_path(), typed)
      refute has_element?(view, typed)
    end

    test "two saves in a row keep the corrected prices, and the toast names the model", ctx do
      opus = ctx.anthropic.models["claude-opus-5-5"]
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-model-open-claude-opus-5-5]") |> render_click()
      price_form = "[data-testid=provider-model-drawer] form[id^=provider-price-]"

      view
      |> form(price_form)
      |> render_submit(%{"form" => %{"price_in" => "2", "price_out" => "3"}})

      assert unmarked(render(settled(view))) =~ "The prices of #{opus.name} are saved."
      assert has_element?(view, price_form <> ~s( input[name="form[price_in]"][value="2"]))
      assert has_element?(view, price_form <> ~s( input[name="form[price_out]"][value="3"]))

      # The saved form is drawn anew, so the button beside it takes the focus.
      assert [["focus", _button]] = after_submit(view, "provider-model-price-save")

      # The second Save sends what the drawer shows, untouched.
      view |> form(price_form) |> render_submit()
      settled(view)
      saved = reread(opus, ctx.site)
      assert {Decimal.to_string(saved.price_in), Decimal.to_string(saved.price_out)} == {"2", "3"}
    end
  end

  describe "Remove a model" do
    setup ctx do
      Map.put(ctx, :mine, by_hand!(ctx, "claude-hand"))
    end

    defp by_hand!(ctx, model_id) do
      ctx.opts
      |> Keyword.merge(
        provider_id: ctx.anthropic.provider.id,
        model_id: model_id,
        added_by_hand?: true
      )
      |> MishkaAutomation.Dev.Generator.model()
      |> MishkaAutomation.Dev.Generator.generate()
      |> MishkaAutomation.Dev.Generator.conformed()
    end

    defp open_drawer(view, model_id) do
      view |> element("[data-testid=provider-model-open-#{model_id}]") |> render_click()
      view
    end

    # Closing takes the focus back itself, or runs what the drawer keeps for that.
    defp gives_focus_back?(view, closed) do
      closed =~ "pop_focus" or
        (closed =~ "data-focus-back" and
           has_element?(view, ~s(#provider-model-drawer[data-focus-back*="pop_focus"])))
    end

    defp confirm_removal(view) do
      view |> element("[data-testid=provider-model-remove]") |> render_click()
      assert text(view, "[data-role=gervaz-question]") =~ ~s(Remove &quot;claude-hand&quot;?)
      render_submit(view, "question_confirm", %{})
      view
    end

    test "in its drawer after a confirm; a second tab with the drawer open loses it too", ctx do
      view = ctx.site_conn |> open("anthropic") |> open_drawer("claude-hand")
      other = ctx.site_conn |> open("anthropic") |> open_drawer("claude-hand")
      confirm_removal(view)

      assert unmarked(render(settled(view))) =~ "&quot;claude-hand&quot; was removed."

      for tab <- [view, other] do
        settled(tab)
        assert_push_event(tab, "gervaz:exec-js", %{target: "provider-model-drawer", js: opened})
        assert_push_event(tab, "gervaz:exec-js", %{target: "provider-model-drawer", js: closed})
        assert opened =~ "push_focus" and gives_focus_back?(tab, closed)
        refute has_element?(tab, "[data-testid=provider-model-open-claude-hand]")
      end

      assert {:error, _gone} =
               Ash.get(Model, ctx.mine.id, authorize?: false, tenant: ctx.site.id)
    end

    test "a model the plugin lists has no Remove, and an event sent by hand asks nothing", ctx do
      view = ctx.site_conn |> open("anthropic") |> open_drawer("claude-opus-5-5")
      refute has_element?(view, "[data-testid=provider-model-remove]")
      render_click(view, "model_remove", %{"id" => "claude-opus-5-5"})
      refute has_element?(view, "[data-role=gervaz-question]")
    end

    test "a job that uses it or falls back to it refuses it by name, for a site admin and a master",
         ctx do
      opus = ctx.anthropic.models["claude-opus-5-5"]

      for {job, model, fallback} <- [
            {"default", ctx.mine, opus},
            {"writing", opus, ctx.mine}
          ] do
        {:ok, _job} =
          MishkaAutomation.set_model_job(
            %{job: job, model_id: model.id, fallback_id: fallback.id},
            ctx.opts
          )
      end

      view = ctx.site_conn |> open("anthropic") |> open_drawer("claude-hand") |> confirm_removal()

      said =
        ~s(The job "Default" uses this model. The job "Writing" falls back to this model. Give it another model first.)

      assert view |> settled() |> render() |> unmarked() |> String.replace("&quot;", ~s(")) =~
               said

      assert has_element?(view, "[data-testid=provider-model-open-claude-hand]")

      provider = Providers.find(ctx.site.id, "anthropic")
      master = create_admin("master288@example.com")

      for actor <- [ctx.admin, master] do
        assert {:error, sentence} = Providers.remove_model(actor, provider, "claude-hand")
        assert unmarked(sentence) == said
      end

      free = by_hand!(ctx, "claude-spare")
      provider = Providers.find(ctx.site.id, "anthropic")

      {answer, sources} =
        MishkaAutomation.Test.Case.queries(fn ->
          Providers.remove_model(master, provider, "claude-spare")
        end)

      assert answer == :ok
      assert Enum.count(sources, &(&1 == "mishka_automation_model_jobs")) == 1
      assert {:error, _gone} = Ash.get(Model, free.id, authorize?: false, tenant: ctx.site.id)
      assert {:error, :refused} = Providers.remove_model(master, provider, "no-such-model")
    end
  end

  describe "the Limits tab" do
    test "opens with the provider's defaults and saves whole numbers in range", ctx do
      view = open(ctx.site_conn, "anthropic", "limits")

      assert has_element?(
               view,
               "[data-testid=provider-limits-share]",
               "Requests and tokens a minute are counted on each server."
             )

      html = render(view)
      assert html =~ ~s(name="form[rpm]")
      assert html =~ "0 means no cap of its own."

      view
      |> form("#provider-limits-0-form")
      |> render_submit(%{
        "form" => %{
          "rpm" => "1,200",
          "tpm" => "500000",
          "cap" => "0",
          "timeout" => "900",
          "tries" => "0"
        }
      })

      assert unmarked(render(settled(view))) =~ "The limits of Anthropic are saved."
      limits = ModelProvider.limits(reread(ctx.anthropic.provider, ctx.site))

      assert {limits["rpm"], limits["tpm"], limits["timeout"], limits["tries"]} ==
               {1200, 500_000, 900, 0}
    end

    test "the line under the limits says what each of several servers takes" do
      assert unmarked(ProviderLimitsForm.shared_out(%{"rpm" => 600}, 3)) =~
               "With 3 servers, each takes 200 of the 600 requests a minute."
    end

    test "a provider plugin's own limits are the defaults of a provider not set yet", _ctx do
      assert %{"rpm" => rpm, "timeout" => timeout} = ModelProvider.limits(%{kind: "anthropic"})
      assert is_integer(rpm) and is_integer(timeout)
    end
  end

  describe "a provider's first key" do
    test "adds only the plugin's current models: the newest of each family", ctx do
      :ok = AI.key_check()

      {:ok, _saved} =
        ProviderKeys.save(ctx.admin, ctx.site.id, %{
          provider: "openai",
          face: "first",
          key: "sk-test-not-real-0265"
        })

      ids = Enum.map(Providers.find(ctx.site.id, "openai").models, & &1.id)
      catalog = Providers.catalog_of(ctx.site.id, "openai", nil)

      assert ids != []
      assert catalog != []
      assert Enum.all?(catalog, &(&1.id not in ids))
      assert Enum.all?(catalog, &(&1.current? == false))
    end
  end

  describe "as a master" do
    test "on the site they picked, a model is added and priced on that site", ctx do
      master = create_admin("master265@example.com")
      :ok = AdminSite.keep(master, ctx.site.id)
      conn = log_in(build_conn_for_host(), master)

      view = open(conn, "anthropic")
      view |> element("[data-testid=provider-add-model]") |> render_click()

      view
      |> form("#provider-model-1-form")
      |> render_submit(%{"form" => %{"model_id" => "claude-haiku-5-5"}})

      settled(view)

      assert [%{site_id: site_id}] =
               Model
               |> Ash.Query.filter(model_id == "claude-haiku-5-5")
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)

      assert site_id == ctx.site.id
    end
  end

  describe "another site's provider" do
    test "its models, jobs and limits cannot be changed from this site", ctx do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      %{provider: theirs, models: %{"gpt-5.5" => gpt}} =
        model_provider!("openai", ~w(gpt-5.5), actor: other_admin, tenant: other.id)

      assert {:error, _refused} =
               Providers.add_model(ctx.admin, other.id, theirs.slug, %{"model_id" => "gpt-6"})

      assert {:error, _refused} =
               Providers.save_limits(ctx.admin, other.id, theirs.slug, %{
                 "rpm" => "5",
                 "tpm" => "5000",
                 "cap" => "0",
                 "at_cap" => "stop",
                 "timeout" => "60",
                 "tries" => "1"
               })

      assert {:error, _refused} = Providers.use_for_job(ctx.admin, other.id, "default", gpt.id, 2)

      assert {:error, _refused} =
               Providers.remove_model(ctx.admin, Providers.find(other.id, theirs.slug), "gpt-5.5")

      assert %Model{} = reread(gpt, other)
      assert Providers.catalog_of(ctx.site.id, theirs.slug, nil) == []
      assert reread(theirs, other).limits == theirs.limits
    end
  end
end
