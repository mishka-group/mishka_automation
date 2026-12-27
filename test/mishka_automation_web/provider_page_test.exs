# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ProviderPageTest do
  @moduledoc """
  One model provider's page (#264): its states (connected, not connected for a key or an
  address, turned off, connected just now), its four numbers from the usage rows (two queries,
  live on the site's spend), the Overview's facts and each job's calls, the Keys tab, the key
  window's four faces and their refusals (in the page's words, never the key), a key checked
  with one listing call before it is sealed (a refused one saves nothing and keeps every field
  but the key), a key the test refuses keeping the window open, Test it with no model to test,
  and Turn it off asking why. As a site admin, as a master on the site they picked, and another
  site's provider not here.
  """
  # The stand-in kind is plugged in on a global event, and serve_localhost!/1 caches the site.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.{Connection, Model, ModelProvider}
  alias MishkaAutomation.Memory.Connections
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaAutomation.Test.Helpers.Http
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite

  setup :serve_localhost!
  setup :set_req_test_to_shared

  setup %{site: site} do
    AI.plug_stand_in()
    AI.key_check()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    %{
      admin: admin,
      opts: opts,
      site_conn: log_in(build_conn_for_host(), admin),
      anthropic: model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)
    }
  end

  defp open(conn, slug, tab \\ nil) do
    {:ok, view, _html} = live(conn, Routes.provider_path(slug, tab))
    render_async(view)
    view
  end

  # Each render waits for the messages sent to the page before it.
  defp settled(view) do
    render(view)
    render(view)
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

  # A server of the site's own is added in the window with the model base.en, and answers every chat
  # with `status` and `body`. Answers the page after its test and its words.
  defp own_server!(ctx, status, body, type \\ "application/json") do
    port = Http.listen!(fn _asked -> {status, [{"content-type", type}], body} end)
    view = open(ctx.site_conn, "local")
    view |> element("[data-testid=provider-add]") |> render_click()
    typed = %{"address" => "http://localhost:#{port}/v1", "model" => "base.en"}
    view |> form("#provider-key-form-1-form") |> render_submit(%{"form" => typed})
    settled(view)
    Oban.drain_queue(queue: :automation)
    {view, view |> settled() |> unmarked()}
  end

  # A field typed key by key as a browser sends it: `_target` names it, `more` is what the others hold.
  defp type(view, field, text, more) do
    for size <- 1..String.length(text),
        do: change(view, field, Map.put(more, field, String.slice(text, 0, size)))
  end

  defp change(view, field, typed) do
    view
    |> form("#provider-key-form-1-form")
    |> render_change(%{"_target" => ["form", field], "form" => typed})
  end

  defp named?(view, ""),
    do: not has_element?(view, ~S|input[name="form[name]"][value]:not([value=""])|)

  defp named?(view, name), do: has_element?(view, ~s|input[name="form[name]"][value="#{name}"]|)

  defp own_servers(ctx),
    do: ctx.site.id |> Providers.list() |> Enum.filter(&(&1.kind == "local" and &1.on?))

  defp stat(view, key), do: text(view, "[data-testid=provider-stat-#{key}]")

  defp reread(record, site),
    do: Ash.get!(record.__struct__, record.id, authorize?: false, tenant: site.id)

  describe "its numbers" do
    test "come from the usage rows of its own models, in two queries", ctx do
      today = MishkaAutomation.Spend.today(ctx.site.id)

      usage!(ctx.site,
        provider: "anthropic",
        model: "claude-opus-5-5",
        job: "default",
        cost: "3.50",
        tokens_in: 600,
        cache_read: 300,
        cache_write: 100,
        day: today
      )

      usage!(ctx.site,
        provider: "anthropic",
        model: "claude-sonnet-5-5",
        cost: "0.50",
        refused: true,
        day: today
      )

      # Another provider's call counts only in "for all models".
      usage!(ctx.site, provider: "openai", model: "gpt-5.5", cost: "6.00", day: today)
      # With a second provider of its kind, a model this one does not list is not its call.
      model_provider!("anthropic", [], ctx.opts ++ [name: "Anthropic EU"])
      usage!(ctx.site, provider: "anthropic", model: "claude-elsewhere", cost: "9.00", day: today)

      ids = Enum.map(Providers.find(ctx.site.id, "anthropic").models, & &1.id)

      own = SpendPage.own(ctx.site.id, ctx.anthropic.provider, ids)
      assert own.models == ids

      {numbers, sources} =
        MishkaAutomation.Test.Case.queries(fn ->
          SpendPage.provider(ctx.site.id, own, ctx.admin)
        end)

      assert Enum.count(
               sources,
               &(&1 in ["mishka_automation_usage_days", "mishka_automation_usages"])
             ) ==
               2

      assert Decimal.equal?(numbers.spent, "4.00")
      assert Decimal.equal?(numbers.all_spent, "19.00")
      assert {numbers.calls, numbers.all_calls, numbers.refused} == {2, 4, 1}
      assert {numbers.cache_read, numbers.input} == {300, 1000}

      view = open(ctx.site_conn, "anthropic")
      assert stat(view, "spend") =~ "$4.00"

      assert stat(view, "spend") =~
               "of $19.00 for all models; paid tools and coding agents are not in it"

      assert stat(view, "calls") =~ "2"
      assert stat(view, "calls") =~ "chosen on a few steps"
      assert stat(view, "refused") =~ "1"
      assert stat(view, "refused") =~ "a refused call goes to its job&#39;s fallback"
      assert stat(view, "cache") =~ "30%"
      refute has_element?(view, "[data-testid=provider-stats] [data-sample]")
    end

    test "are every call of its kind when it is the site's only provider of it, as By model counts them",
         ctx do
      %{provider: openai} = model_provider!("openai", ~w(gpt-5.5), ctx.opts)
      usage!(ctx.site, provider: "openai", model: "gpt-5.5", cost: "1.20")
      # A model it does not list, from an older row or a sample: still a call of its kind.
      usage!(ctx.site, provider: "openai", model: "gpt-5-mini", cost: "4.83")
      # What Knowledge embeds with it is in the provider's spend, as in its cap.
      usage!(ctx.site,
        kind: :knowledge,
        provider: "openai",
        model: "text-embedding-3-small",
        cost: "0.50"
      )

      usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", cost: "2.00")

      assert SpendPage.own(ctx.site.id, openai, ["gpt-5.5"]).models == :every

      by_model =
        ctx.site.id
        |> MishkaAutomation.Spend.Budgets.models(ctx.admin)
        |> Map.fetch!(:parts)
        |> Enum.filter(&(&1[:provider] == "openai"))
        |> Enum.reduce(Decimal.new(0), &Decimal.add(&1.cost, &2))

      assert Decimal.equal?(by_model, "6.03")

      view = open(ctx.site_conn, openai.slug)
      assert stat(view, "spend") =~ "$6.53"
      assert stat(view, "calls") =~ "3"
    end

    test "say no price for a model nobody knows the price of", ctx do
      usage!(ctx.site, provider: "anthropic", model: "claude-unknown-9")
      view = open(ctx.site_conn, "anthropic")

      assert stat(view, "spend") =~ "no price" and
               stat(view, "spend") =~ "the price of no model is known"

      refute stat(view, "spend") =~ "$0"
    end

    test "are zeros with their notes before the first call, and follow a new call live", ctx do
      view = open(ctx.site_conn, "anthropic")
      assert stat(view, "spend") =~ "$0.00"
      assert stat(view, "calls") =~ "no call yet today"
      assert stat(view, "refused") =~ "none"
      assert stat(view, "cache") =~ "0%"

      usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", cost: "1.25")
      render_async(view)
      settled(view)
      render_async(view)

      assert stat(view, "spend") =~ "$1.25"
      assert stat(view, "calls") =~ "most of the AI steps"
    end

    test "of a provider connected on the open page say its zeros beside every model's spend",
         ctx do
      usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", cost: "1.25")
      view = open(ctx.site_conn, "google")
      other = open(ctx.site_conn, "google")
      assert stat(view, "calls") =~ "it is not connected"
      view |> element("[data-testid=provider-add]") |> render_click()

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{"form" => %{"key" => "gk-test-not-a-real-key-0911"}})

      for page <- [view, other] do
        settled(page)
        render_async(page)
        refute text(page, "[data-testid=provider-state]") == "Not connected"
        assert stat(page, "spend") =~ "$0.00"
        assert stat(page, "spend") =~ "of $1.25 for all models"
        assert stat(page, "calls") =~ "no call yet today"
      end
    end

    test "say n/a for a provider not connected", ctx do
      view = open(ctx.site_conn, "google")
      assert stat(view, "calls") =~ "it is not connected"
      assert stat(view, "cache") =~ "n/a"
      assert stat(view, "spend") =~ "nothing yet"
    end

    test "count the calls of each job that uses its models today", ctx do
      opus = ctx.anthropic.models["claude-opus-5-5"]

      {:ok, _saved} =
        Providers.save_jobs(ctx.admin, ctx.site.id, %{
          "default" => %{"model" => opus.id, "fallback" => "stop"}
        })

      for _call <- 1..3,
          do: usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", job: "default")

      usage!(ctx.site, provider: "anthropic", model: "claude-opus-5-5", job: "writing")

      view = open(ctx.site_conn, "anthropic")
      assert text(view, "[data-testid=provider-job-calls-default]") == "3"
      refute has_element?(view, "[data-testid=provider-jobs] [data-sample]")
    end

    test "name the jobs that use each model, on Overview and on Models", ctx do
      opus = ctx.anthropic.models["claude-opus-5-5"]
      view = open(ctx.site_conn, "anthropic")
      assert text(view, "[data-testid=provider-jobs-empty]") =~ "No job uses its models"

      {:ok, _saved} =
        Providers.save_jobs(ctx.admin, ctx.site.id, %{
          "default" => %{"model" => opus.id, "fallback" => "stop"}
        })

      view = open(ctx.site_conn, "anthropic")
      assert text(view, "[data-testid=provider-job]") =~ "Default"

      view |> element("[data-testid=record-tabs-models]") |> render_click()
      settled(view)
      assert has_element?(view, "[data-testid=provider-model]", "Default")
    end
  end

  describe "its states" do
    test "connected: a pulsing pill, its facts and the plugin it comes from",
         ctx do
      view = open(ctx.site_conn, "anthropic")
      assert text(view, "[data-testid=provider-state]") == "Connected"
      assert has_element?(view, "[data-testid=provider-state] .mk-pulse-g")
      facts = text(view, "[data-testid=provider-facts]")
      assert facts =~ "Comes from the plugin AI steps and budgets"
      assert facts =~ "Runs that start by themselves May use it, with the API key"
      assert has_element?(view, "[data-testid=provider-connection]", "Open its connection")
      refute has_element?(view, "[data-testid=provider-setup]")
      assert has_element?(view, "#page-live")
    end

    test "not connected, for a key: an indigo pill that does not pulse and a dashed band", ctx do
      view = open(ctx.site_conn, "google")
      assert text(view, "[data-testid=provider-state]") == "Not connected"
      refute has_element?(view, "[data-testid=provider-state] [class*=mk-pulse]")
      assert text(view, "[data-testid=provider-band-title]") == "No key yet"

      assert text(view, "[data-testid=provider-band-text]") ==
               "Add an API key of Google. Its models are listed and tested, and then a job can use them."

      assert text(view, "[data-testid=provider-jobs-empty]") =~
               "Connect it first. Then its models can do a job."

      view |> element("[data-testid=record-tabs-keys]") |> render_click()

      assert text(view, "[data-testid=provider-keys-empty]") =~
               "Add an API key to connect Google."
    end

    test "not connected, for an address: the band asks for the address", ctx do
      view = open(ctx.site_conn, "local")
      assert text(view, "[data-testid=provider-band-title]") == "No address yet"
      assert text(view, "[data-testid=provider-band-text]") =~ "It must speak the OpenAI API."
      assert text(view, "[data-testid=provider-band-add]") == "Add an address"
    end

    test "turned off: a grey band with Turn it on", ctx do
      ctx.anthropic.provider
      |> Ash.Changeset.for_update(:update, %{turned_off: true, reason: "Paused"}, ctx.opts)
      |> Ash.update!()

      view = open(ctx.site_conn, "anthropic")
      assert text(view, "[data-testid=provider-state]") == "Turned off"
      assert text(view, "[data-testid=provider-band-title]") == "Anthropic is turned off"

      assert text(view, "[data-testid=provider-band-text]") ==
               "No step can call its models. Jobs that used them run on their fallback. The key is still sealed here."

      assert text(view, "[data-testid=provider-jobs-empty]") =~ "It is turned off"
      refute text(view, "[data-testid=provider-jobs-empty]") =~ "Connect it first"
      view |> element("[data-testid=provider-jobs-on]") |> render_click()
      assert unmarked(settled(view)) =~ "Anthropic is on again."
    end
  end

  describe "the Keys tab" do
    test "streams its keys with what each is used for, its seal, last use and health", ctx do
      view = open(ctx.site_conn, "anthropic", "keys")
      row = text(view, "[data-testid=provider-key-row]")
      assert row =~ "Anthropic key"
      assert row =~ "Everything"
      assert row =~ "sealed ••••••••"
      assert row =~ "never"
      refute row =~ "never yet"
      assert has_element?(view, "[data-testid=provider-add-key]", "Add a second key")
    end

    test "says when a key last signed a model call, on the open page", ctx do
      [%{connection: connection}] = Providers.find(ctx.site.id, "anthropic").keys
      view = open(ctx.site_conn, "anthropic", "keys")
      assert text(view, "[data-testid=provider-key-row]") =~ "never"

      # What a call does, then the Keeper's minute tick.
      :ok = Connections.noted(connection, false)
      :ok = Connections.flush()
      settled(view)

      row = text(view, "[data-testid=provider-key-row]")
      assert row =~ "just now"
      refute row =~ "never"
    end
  end

  describe "the key window" do
    test "a short key is refused in the page's words and nothing is saved", ctx do
      view = open(ctx.site_conn, "google")
      view |> element("[data-testid=provider-add]") |> render_click()
      assert render(view) |> unmarked() =~ "Add a key for Google"
      assert render(view) |> unmarked() =~ "It is sealed when it is saved and never shown again."
      assert text(view, "[data-testid=provider-key-save]") == "Seal it and test"

      html =
        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{"form" => %{"key" => "short"}})
        |> unmarked()

      assert html =~ "This looks too short for a key."
      refute html =~ "secret"
      assert Providers.find(ctx.site.id, "google").on? == false
    end

    test "a new key is sealed, never drawn, and the window waits for the test", ctx do
      view = open(ctx.site_conn, "google")
      view |> element("[data-testid=provider-add]") |> render_click()
      key = "gk-test-not-a-real-key-0042"

      {html, log} =
        ExUnit.CaptureLog.with_log(fn ->
          view
          |> form("#provider-key-form-1-form")
          |> render_submit(%{"form" => %{"key" => key}})

          settled(view)
        end)

      refute html =~ key
      refute log =~ key
      refute view.pid |> :sys.get_state() |> inspect(limit: :infinity) =~ key
      assert text(view, "[data-testid=provider-key-save]") == "Testing…"
      assert text(view, "[data-testid=provider-state]") =~ "Testing"

      assert %ModelProvider{testing_at: %DateTime{}} =
               Providers.find(ctx.site.id, "google").row |> reread(ctx.site)
    end

    test "an address must be https or localhost, and its model's name is needed", ctx do
      view = open(ctx.site_conn, "local")
      view |> element("[data-testid=provider-add]") |> render_click()
      assert render(view) |> unmarked() =~ "Add the address of your model"

      assert render(view) |> unmarked() =~
               "It must start with https://, or http:// for localhost. An address inside this network, localhost too, works only when the config of the server allows its host."

      html =
        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{"form" => %{"address" => "http://models.example/v1", "model" => ""}})
        |> unmarked()

      assert html =~ "An address that starts with https://, or http://localhost."
      assert html =~ "Type the name of the model at that address."
    end

    test "More takes the address for search by meaning, and says the one known for the service",
         ctx do
      view = open(ctx.site_conn, "openai_compatible")
      view |> element("[data-testid=provider-add]") |> render_click()
      form = form(view, "#provider-key-form-1-form")
      assert [_above, more] = view |> render() |> String.split(~s(data-group="more"))
      assert more =~ ~s(name="form[embeds_url]")
      assert unmarked(more) =~ "Empty: the address above."

      html =
        render_change(form, %{
          "form" => %{
            "address" => "https://opencode.ai/inference/go/anthropic",
            "wire" => "anthropic"
          }
        })

      assert unmarked(html) =~ "Empty: https://opencode.ai/inference/go/openai/v1."

      typed = %{
        "address" => "http://localhost:4998/anthropic",
        "wire" => "anthropic",
        "model" => "our-model-1",
        "embeds_url" => "http://localhost:4998/openai/v1",
        "name" => "Our gateway",
        "key" => "gw-test-not-a-real-key-01"
      }

      render_submit(form, %{"form" => typed})
      settled(view)

      assert [%{embeds_url: "http://localhost:4998/openai/v1"}] =
               MishkaAutomation.ModelProvider
               |> Ash.Query.filter(base_url == "http://localhost:4998/anthropic")
               |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    test "Add an address offers the key the site has for that host, and asks for none then",
         ctx do
      typed = %{
        provider: "local",
        face: "address",
        address: "http://localhost:4998/v1",
        model: "our-model-1",
        address_key: "lk-test-not-a-real-key-07",
        unattended: true
      }

      {:ok, %{connection_name: name}} =
        MishkaAutomation.Settings.ProviderKeys.save(ctx.opts[:actor], ctx.site.id, typed)

      %{id: id} =
        MishkaAutomation.Connection
        |> Ash.Query.filter(name == ^name)
        |> Ash.read_one!(authorize?: false, tenant: ctx.site.id)

      view = open(ctx.site_conn, "openai_compatible")
      view |> element("[data-testid=provider-add]") |> render_click()
      form = form(view, "#provider-key-form-1-form")
      refute render(view) =~ ~s(name="form[held_key]")

      typed = %{
        "address" => "http://localhost:4998/gateway",
        "model" => "our-model-2",
        "name" => "Our gateway"
      }

      html = render_change(form, %{"form" => typed})
      assert html =~ ~s(name="form[held_key]")
      assert html =~ ~s(name="form[key]")
      assert unmarked(html) =~ name

      typed = Map.put(typed, "held_key", id)
      refute render_change(form, %{"form" => typed}) =~ ~s(name="form[key]")
      render_submit(form, %{"form" => typed})
      settled(view)
      assert %{keys: [%{connection: %{id: ^id}}]} = Providers.find(ctx.site.id, "our-gateway")
    end

    test "an error of a field under More opens it", ctx do
      view = open(ctx.site_conn, "local")
      view |> element("[data-testid=provider-add]") |> render_click()

      typed = %{
        "address" => "http://localhost:4998/anthropic",
        "model" => "our-model-1",
        "embeds_url" => "http://other.example/v1"
      }

      view |> form("#provider-key-form-1-form") |> render_submit(%{"form" => typed})
      settled(view)
      assert has_element?(view, "[data-group=more] details [id*=group-more-opened]")
    end

    test "a model on a server the host does not allow is refused in the window, and not saved",
         ctx do
      view = open(ctx.site_conn, "local")
      view |> element("[data-testid=provider-add]") |> render_click()

      # What it needs stands above "More".
      assert [_above, needed, more] =
               view |> render() |> String.split(~r/data-group="(needed|more)"/)

      for name <- ~w(address model), do: assert(needed =~ ~s(name="form[#{name}]"))
      refute more =~ ~s(name="form[address]")

      typed = %{"address" => "http://127.0.0.1:9999/v1", "model" => "our-model-1"}
      view |> form("#provider-key-form-1-form") |> render_submit(%{"form" => typed})
      html = settled(view)

      assert text(view, "[data-testid=provider-key-refused]") =~
               "allows it by adding &quot;127.0.0.1&quot; to private_hosts of MishkaAutomation.AI.Auth"

      assert html =~ typed["address"]
      assert text(view, "[data-testid=provider-state]") == "Not connected"

      # It was about the address as it was: another one is not refused yet.
      other = Map.put(typed, "address", "http://127.0.0.1:9998/v1")
      view |> form("#provider-key-form-2-form") |> render_change(%{"form" => other})
      settled(view)
      refute has_element?(view, "[data-testid=provider-key-refused]")
      assert %{row: nil, on?: false} = Providers.find(ctx.site.id, "local")
    end

    test "Replace the key asks why, and keeps the one connection", ctx do
      [%{connection: connection}] = Providers.find(ctx.site.id, "anthropic").keys
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-key]") |> render_click()
      assert render(view) |> unmarked() =~ "Replace the key of Anthropic"

      html =
        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{"form" => %{"key" => "sk-ant-test-not-real-0099", "why" => ""}})
        |> unmarked()

      assert html =~ "Say why"

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{
        "form" => %{"key" => "sk-ant-test-not-real-0099", "why" => "Rotated each quarter"}
      })

      refute settled(view) =~ "sk-ant-test-not-real-0099"
      assert [%{connection: %{id: id}}] = Providers.find(ctx.site.id, "anthropic").keys
      assert id == connection.id
    end

    test "a second key's name is one no connection of the site holds", ctx do
      view = open(ctx.site_conn, "anthropic", "keys")
      view |> element("[data-testid=provider-add-key]") |> render_click()
      assert render(view) |> unmarked() =~ "Add a second key for Anthropic"
      assert text(view, "[data-testid=provider-key-save]") == "Seal the key"

      form = view |> element("#provider-key-form-1-form") |> render()

      assert ["form[name]", "form[use]", "form[key]"] ==
               ~r/name="(form\[(?:name|use|key)\])"/
               |> Regex.scan(form, capture: :all_but_first)
               |> List.flatten()
               |> Enum.uniq()

      html =
        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{
          "form" => %{"name" => "anthropic KEY", "key" => "sk-ant-test-not-real-0100"}
        })
        |> unmarked()

      assert html =~ "A key with this name exists."

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{
        "form" => %{"name" => "Spare key", "use" => "spare", "key" => "sk-ant-test-not-real-0100"}
      })

      assert unmarked(settled(view)) =~ "&quot;Spare key&quot; was sealed."
      assert text(view, "#provider-key-rows") =~ "Spare key Used for A spare"
    end

    test "a key the test refuses keeps the window open with the provider's sentence", ctx do
      stand_in = AI.stand_in!([])

      %{provider: provider} =
        AI.provider!(stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          kind: :stand_in,
          models: ["stand-in-small"],
          conformed: false
        )

      view = open(ctx.site_conn, provider.slug)
      view |> element("[data-testid=provider-key]") |> render_click()

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{"form" => %{"key" => "sk-stand-in-refused-01", "why" => "A new key"}})

      settled(view)
      AIStandIn.add!(stand_in, [{:status, 401}])
      Oban.drain_queue(queue: :automation)
      settled(view)

      assert text(view, "[data-testid=provider-key-refused]") ==
               "The provider refused the key. Replace the key, then test it again."

      assert text(view, "[data-testid=provider-key-save]") == "Seal it and test"
      assert text(view, "[data-testid=provider-state]") == "Did not pass its test"

      {:ok, settings, _html} = live(ctx.site_conn, Routes.settings_path("models"))

      assert settings
             |> element("[data-testid=settings-provider-#{provider.slug}]")
             |> render()
             |> unmarked() =~ "Did not pass its test"
    end

    test "a server with no list of models and no chat, as one of Whisper, is added and says what to do",
         ctx do
      AI.key_check(404)
      {view, said} = own_server!(ctx, 404, ~s({"detail":"Not Found"}))

      refute has_element?(view, "[data-testid=provider-key-refused]")
      assert said =~ "is added. It gives no list of its models"
      assert said =~ "type the id of each one you add under Models"
      assert said =~ "It answers no chat at this address (The provider answered 404: Not Found)."
      assert said =~ "pick it in Settings, Knowledge"

      assert [%{models: [%{name: "base.en"}]}] = own_servers(ctx)
    end

    test "a server with a list of models says nothing of one", ctx do
      {_view, said} = own_server!(ctx, 404, "Not here", "text/plain")
      assert said =~ "is connected. Testing its models now."
      refute said =~ "no list of its models"
      assert said =~ "(The provider answered 404: no reason given)."
    end

    test "a key replaced on a server with no chat is replaced, not added", ctx do
      AI.key_check(404)
      {_view, _said} = own_server!(ctx, 404, ~s({"detail":"Not Found"}))
      [%{id: slug}] = own_servers(ctx)

      view = open(ctx.site_conn, slug)
      view |> element("[data-testid=provider-key]") |> render_click()
      typed = %{"address_key" => "lk-test-not-a-real-key-08", "why" => "It asks for one now"}
      view |> form("#provider-key-form-1-form") |> render_submit(%{"form" => typed})
      settled(view)
      Oban.drain_queue(queue: :automation)

      said = view |> settled() |> unmarked()
      refute has_element?(view, "[data-testid=provider-key-refused]")
      assert said =~ "The key was replaced. Testing it now."
      refute said =~ "is added"
      assert said =~ "It answers no chat at this address"
    end

    for {status, said} <- [
          {401, "The provider refused the key."},
          {400, "The provider answered 400: No."}
        ] do
      test "a server whose first call answers #{status} still keeps the window open", ctx do
        {view, _said} = own_server!(ctx, unquote(status), ~s({"error":{"message":"No."}}))
        assert text(view, "[data-testid=provider-key-refused]") =~ unquote(said)
      end
    end

    test "a key is checked first with one listing call on its wire, signed with that key", ctx do
      view = open(ctx.site_conn, "google")
      view |> element("[data-testid=provider-add]") |> render_click()
      key = "gk-test-not-a-real-key-0901"

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{"form" => %{"key" => key}})

      assert_receive {:key_checked, "/v1beta/models", %{"x-goog-api-key" => ^key}}
      refute_received {:key_checked, _path, _headers}
      assert %{on?: true} = Providers.find(ctx.site.id, "google")
    end

    test "a key the provider refuses saves nothing, and the window keeps every field but the key",
         ctx do
      AI.key_check(401)
      view = open(ctx.site_conn, "google")
      view |> element("[data-testid=provider-add]") |> render_click()
      key = "gk-test-not-a-real-key-0902"

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{"form" => %{"key" => key, "unattended" => "false"}})

      html = settled(view)
      assert text(view, "[data-testid=provider-key-refused]") == "The provider refused the key."
      assert has_element?(view, "#provider-key-form-2-form")
      refute html =~ key
      refute view.pid |> :sys.get_state() |> inspect(limit: :infinity) =~ key
      assert text(view, "[data-testid=provider-key-save]") == "Seal it and test"

      assert %{row: nil, on?: false} = Providers.find(ctx.site.id, "google")
      assert Ash.read!(Model, authorize?: false, tenant: ctx.site.id) |> length() == 2
      assert Ash.read!(Connection, authorize?: false, tenant: ctx.site.id) |> length() == 1
    end

    test "Replace the key with one the provider refuses keeps the old key and the why", ctx do
      [%{connection: connection}] = Providers.find(ctx.site.id, "anthropic").keys
      AI.key_check(403)
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-key]") |> render_click()

      view
      |> form("#provider-key-form-1-form")
      |> render_submit(%{
        "form" => %{"key" => "sk-ant-test-not-real-0903", "why" => "Rotated each quarter"}
      })

      assert_receive {:key_checked, "/v1/models", %{"x-api-key" => "sk-ant-test-not-real-0903"}}
      settled(view)
      assert text(view, "[data-testid=provider-key-refused]") == "The provider refused the key."

      assert view
             |> element("#provider-key-form-2-form input[name='form[why]']")
             |> render() =~ ~s(value="Rotated each quarter")

      assert reread(connection, ctx.site).updated_at == connection.updated_at
    end
  end

  describe "Test it" do
    test "with no model that is on, says there is nothing to test and marks nothing", ctx do
      %{provider: row} = model_provider!("openai", [], ctx.opts)
      view = open(ctx.site_conn, row.slug)
      view |> element("[data-testid=provider-test]") |> render_click()

      assert unmarked(settled(view)) =~ "There is nothing to test yet."
      refute text(view, "[data-testid=provider-facts]") =~ "Did not pass"
      assert %ModelProvider{testing_at: nil, last_test: nil} = reread(row, ctx.site)
    end
  end

  describe "Turn it off" do
    test "asks why, and Undo turns it on again", ctx do
      view = open(ctx.site_conn, "anthropic")
      view |> element("[data-testid=provider-off]") |> render_click()
      assert unmarked(settled(view)) =~ "The contract ended"

      render_submit(view, "question_confirm", %{"reason" => " "})
      assert unmarked(settled(view)) =~ "Please say"
      assert reread(ctx.anthropic.provider, ctx.site).turned_off_at == nil

      render_submit(view, "question_confirm", %{"reason" => "The contract ended"})
      assert unmarked(settled(view)) =~ "Anthropic is off."
      assert reread(ctx.anthropic.provider, ctx.site).turned_off_at

      send(view.pid, {:toast_undo, :provider_on})
      assert unmarked(settled(view)) =~ "Anthropic is on again."
      assert reread(ctx.anthropic.provider, ctx.site).turned_off_at == nil
    end
  end

  # The page hands a master on a picked site on as that site's admin (`AdminSite.acting/2`), so
  # both run the site actions here; the master's own, which an agent of a master runs, are in
  # `MishkaAutomation.Settings.ProvidersTest`.
  for person <- [:site_admin, :master] do
    describe "as a #{person}, a connected provider" do
      @describetag person: person

      setup :signed_in_as

      test "is marked by its state alone, on its page and on its card in Settings", ctx do
        view = open(ctx.conn, "anthropic")
        assert text(view, "[data-testid=provider-state]") == "Connected"
        refute unmarked(render(view)) =~ "the default"

        {:ok, settings, _html} = live(ctx.conn, Routes.settings_path("models"))
        card = text(settings, "[data-testid=settings-provider-anthropic]")
        assert card =~ "2 models"
        refute card =~ "default"
      end
    end

    describe "as a #{person}, through the key window" do
      @describetag person: person

      setup :signed_in_as

      test "a first key, then a new one in its place, then a second one are sealed on the site",
           ctx do
        first = "gk-test-not-a-real-key-0777"
        replaced = "gk-test-not-a-real-key-0778"
        second = "gk-test-not-a-real-key-0779"

        seal(ctx.conn, "google", nil, "provider-add", %{"key" => first})

        assert %{on?: true, keys: [%{connection: connection}]} =
                 Providers.find(ctx.site.id, "google")

        assert %Connection{site_id: site_id} = reread(connection, ctx.site)
        assert site_id == ctx.site.id
        assert sealed(ctx.site, connection) == first

        seal(ctx.conn, "google", nil, "provider-key", %{"key" => replaced, "why" => "Rotated"})

        assert %{keys: [%{connection: %{id: same}}]} = Providers.find(ctx.site.id, "google")
        assert same == connection.id
        assert sealed(ctx.site, connection) == replaced

        seal(ctx.conn, "google", "keys", "provider-add-key", %{
          "name" => "Spare key",
          "use" => "spare",
          "key" => second
        })

        assert %{keys: [%{connection: %{id: ^same}}, %{connection: spare}]} =
                 Providers.find(ctx.site.id, "google")

        assert {sealed(ctx.site, connection), sealed(ctx.site, spare)} == {replaced, second}
      end

      test "a second server is added beside the first, named after its address, and removed again",
           ctx do
        seal(ctx.conn, "local", nil, "provider-add", %{
          "address" => "http://localhost:4998/v1",
          "model" => "our-model-1"
        })

        [%{id: first}] = own_servers(ctx)
        {:ok, settings, _html} = live(ctx.conn, Routes.settings_path("models"))
        settings |> element("[data-testid=settings-models-add]") |> render_click()

        assert has_element?(
                 settings,
                 ~s([data-testid=settings-provider-drawer] a[href$="/local"])
               )

        # The first server's page leads there too, and the page says that this is one more.
        one = open(ctx.conn, first)
        one |> element("a[data-testid=provider-another]") |> render_click()
        assert_redirect(one, Routes.provider_path("local"))

        view = open(ctx.conn, "local")
        assert text(view, "[data-testid=provider-state]") == "Not connected"
        assert text(view, "[data-testid=provider-band-title]") == "Another server of your own"
        refute text(view, "[data-testid=provider-band-text]") =~ "a model you host"
        refute has_element?(view, "[data-testid=provider-remove]")
        refute has_element?(view, "[data-testid=provider-another]")
        view |> element("[data-testid=provider-add]") |> render_click()

        # The name follows the address, until the person types one.
        for {address, name} <- [
              {"http://localhost", "localhost"},
              {"http://localhost:", "localhost"},
              {"http://localhost:49", "localhost:49"},
              {"http://localhost:4997/v1", "localhost:4997"}
            ] do
          view
          |> form("#provider-key-form-1-form")
          |> render_change(%{"form" => %{"address" => address}})

          assert has_element?(view, ~s(input[name="form[name]"][value="#{name}"]))
        end

        view
        |> form("#provider-key-form-1-form")
        |> render_change(%{"form" => %{"name" => "Speech"}})

        view
        |> form("#provider-key-form-1-form")
        |> render_change(%{"form" => %{"address" => "http://localhost:4996/v1"}})

        view
        |> form("#provider-key-form-1-form")
        |> render_submit(%{"form" => %{"model" => "our-model-1"}})

        settled(view)
        assert_patch(view, Routes.provider_path("speech"))
        assert own_servers(ctx) |> Enum.map(& &1.id) == [first, "speech"]

        view = open(ctx.conn, "speech")
        view |> element("[data-testid=provider-remove]") |> render_click()
        question = text(view, "[data-role=gervaz-question]")
        assert question =~ "Remove &quot;Speech&quot;?"
        assert question =~ "This cannot be taken back."
        render_submit(view, "question_confirm", %{})
        assert_redirect(view, Routes.settings_path("models"))
        assert [%{id: ^first}] = own_servers(ctx)
      end

      test "the name follows an address typed faster than the page answers, and one typed by hand stays",
           ctx do
        seal(ctx.conn, "local", nil, "provider-add", %{
          "address" => "http://localhost:4998/v1",
          "model" => "our-model-1"
        })

        view = open(ctx.conn, "local")
        view |> element("[data-testid=provider-add]") |> render_click()

        # Every key is sent before the first answer: the name goes along empty each time.
        type(view, "address", "http://localhost:4997/v1", %{"name" => ""})
        assert named?(view, "localhost:4997")

        # The next field too.
        type(view, "model", "our-model-1", %{
          "address" => "http://localhost:4997/v1",
          "name" => ""
        })

        assert named?(view, "localhost:4997")

        # An address on another host, with a name some keys old.
        type(view, "address", "https://models.example.com/v1", %{"name" => "localhost:4997"})
        assert named?(view, "models.example.com")

        # Emptied by hand it may be typed anew, and then it stays.
        address = %{"address" => "https://models.example.com/v1"}
        change(view, "name", Map.put(address, "name", ""))
        assert named?(view, "")
        type(view, "name", "Speech", address)
        type(view, "address", "http://localhost:4996/v1", %{"name" => "Spee"})
        assert named?(view, "Speech")
      end

      test "a server a job uses is not removed, and the page says which job", ctx do
        seal(ctx.conn, "local", nil, "provider-add", %{
          "address" => "http://localhost:4998/v1",
          "model" => "our-model-1"
        })

        [%{row: server, models: [%{row: model}]}] = own_servers(ctx)
        MishkaAutomation.Dev.Generator.conformed(model)
        {:ok, 1} = Providers.use_for_job(ctx.admin, ctx.site.id, "default", model.id, nil)
        view = open(ctx.conn, server.slug)
        view |> element("[data-testid=provider-remove]") |> render_click()
        render_submit(view, "question_confirm", %{})

        assert unmarked(settled(view)) =~
                 "The job &quot;Default&quot; uses a model of this provider. Give it another model first."

        assert %{row: %{}} = Providers.find(ctx.site.id, server.slug)
        hosted = open(ctx.conn, "anthropic")
        refute has_element?(hosted, "[data-testid=provider-remove]")
      end

      test "a model at an address is named by the id typed for it", ctx do
        seal(ctx.conn, "local", nil, "provider-add", %{
          "address" => "http://localhost:4998/v1",
          "model" => "our-model-1"
        })

        assert [%{added_by_hand?: true, name: "our-model-1"}] =
                 Model
                 |> Ash.Query.filter(model_id == "our-model-1")
                 |> Ash.read!(authorize?: false, tenant: ctx.site.id)
      end
    end
  end

  defp signed_in_as(%{person: :site_admin, site_conn: conn}), do: %{conn: conn}

  defp signed_in_as(%{person: :master, site: site}) do
    master = create_admin("master264@example.com")
    :ok = AdminSite.keep(master, site.id)
    %{conn: log_in(build_conn_for_host(), master)}
  end

  defp seal(conn, slug, tab, button, typed) do
    view = open(conn, slug, tab)
    view |> element("[data-testid=#{button}]") |> render_click()
    view |> form("#provider-key-form-1-form") |> render_submit(%{"form" => typed})
    refute unmarked(settled(view)) =~ "This was not saved."
  end

  defp sealed(site, connection) do
    {:ok, secret, _connection} =
      MishkaAutomation.AI.Auth.key(site.id, to_string(connection.name))

    secret
  end

  describe "another site's provider" do
    test "is not here for a site admin, and its key cannot be sealed", ctx do
      other = create_site!()

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      %{provider: theirs} =
        model_provider!("openai", ~w(gpt-5.5),
          actor: other_admin,
          tenant: other.id,
          name: "Their gateway"
        )

      {:ok, view, _html} = live(ctx.site_conn, Routes.provider_path(theirs.slug))

      assert unmarked(render(view)) =~
               "The model providers of this site are on the Settings page."

      assert {:error, _refused} =
               MishkaAutomation.Settings.ProviderKeys.save(ctx.admin, other.id, %{
                 provider: theirs.slug,
                 face: "replace",
                 key: "sk-test-not-real-0303",
                 why: "Not mine"
               })
    end
  end

  test "a model that did not pass Safety says why on its row and takes no job", ctx do
    model = ctx.anthropic.models["claude-opus-5-5"]
    :ok = MishkaAutomation.Evals.Safety.keep([model.id], ctx.site.id, {:failed, "A tool is held"})

    view = open(ctx.site_conn, "anthropic", "models")

    assert text(view, "[data-testid=provider-model-unsafe-claude-opus-5-5]") =~
             ~r/Opus 5.5 did not pass Safety: the example .*A tool is held.* failed/

    refute has_element?(view, "[data-testid=provider-model-unsafe-claude-sonnet-5-5]")
    view |> element("[data-testid=provider-model-use-claude-opus-5-5]") |> render_click()
    settled(view)
    refute has_element?(view, "#provider-job-window [data-role=gervaz-segmented-control]")

    view |> element("[data-testid=provider-model-use-claude-sonnet-5-5]") |> render_click()
    settled(view)
    assert has_element?(view, "#provider-job-window [data-role=gervaz-segmented-control]")
  end
end
