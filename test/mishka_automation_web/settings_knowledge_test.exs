# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsKnowledgeTest do
  @moduledoc """
  The Knowledge part of the Settings page (#236, #243), where the built-in system's drawer on
  Knowledge sends a person: a model for embeddings is picked, its cost read, started after a
  question, followed live while it embeds and turned off again; a reranker is picked and turned
  off; and the site's model providers that can embed are offered with their models (#271), with the
  reason when there is none. As a master with the site picked and as a site admin who keeps
  Automation's settings.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import ExUnit.CaptureLog, only: [capture_log: 1]
  import MishkaAutomation.Test.Case, only: [plug_in: 2, queries: 1]
  import MishkaAutomation.Test.Knowledge, only: [index!: 1, embed!: 1, on_provider!: 2]
  import MishkaAutomation.Test.Spend, only: [usage!: 2]

  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Knowledge.{Reranker, Spaces, VoiceModel}
  alias MishkaAutomation.KnowledgeSpace
  alias MishkaAutomation.Spend.Budgets
  alias MishkaAutomation.Test.{AI, Leaving}
  alias MishkaCmsCore.Test.Factory

  @path "/admin/dashboard/automation/settings?section=knowledge"

  defmodule ToolLessParser do
    @moduledoc false
    use MishkaAutomation.Knowledge.Parser,
      key: "test.tool_less",
      label: "Org files",
      summary: "Reads Org files through a tool this server lacks.",
      media_types: ["text/org"]

    @impl true
    def parse(_binary, _options), do: {:error, "Org reading is not set up on this server."}

    @impl true
    def ready, do: {:error, "Org reading is not set up on this server. Install org-tool."}
  end

  defmodule ToolLessParsers do
    @moduledoc false
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [ToolLessParser]}}
  end

  setup ctx do
    keeper =
      Factory.create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: ctx.site.id
      )

    on_exit(fn -> MishkaCmsCore.Settings.put(Reranker.key(), %{}, site_id: ctx.site.id) end)
    # A provider that names no embedding model here is asked for its list as the page opens.
    AI.key_check()
    %{keeper: keeper, keeper_conn: log_in(build_conn_for_host(), keeper)}
  end

  defp open(conn) do
    {:ok, view, _html} = live(conn, @path)
    render_async(view)
    view
  end

  defp settled(view) do
    render(view)
    render(view)
    render(view)
  end

  defp text(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> unmarked() |> String.split() |> Enum.join(" ")))
  end

  defp see_cost(view, model) do
    params = %{"form" => %{"embedder" => "test.stub", "model" => model, "connection" => ""}}
    form = element(view, "#knowledge-embedding-0-form")
    render_change(form, params)
    render_submit(form, params)
    settled(view)
  end

  test "a model is priced, started after a question, embeds live and is turned off", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      assert text(view, "[data-testid=settings-knowledge-state]") == ["Off: search by words"]
      refute has_element?(view, "[data-testid=settings-knowledge-live]")

      see_cost(view, "concepts")
      assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
      assert estimate =~ "concepts would embed 1 piece, about 12 tokens, 15 at most."
      assert estimate =~ "Cost under $0.0001"
      assert Spaces.live(ctx.site.id) == nil

      view |> element("[data-testid=settings-knowledge-start]") |> render_click()
      assert view |> render() |> unmarked() =~ "Embed the site with concepts?"
      render_submit(view, "question_confirm", %{})
      settled(view)

      assert %{model: "concepts"} = Spaces.live(ctx.site.id)
      assert text(view, "[data-testid=settings-knowledge-state]") == ["On: concepts"]
      assert [live] = text(view, "[data-testid=settings-knowledge-live]")
      assert live =~ "0 of 1 pieces (0%)"

      topic = "automation:knowledge_space:#{ctx.site.id}:changed"
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
      embed!(ctx.site)
      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic}
      settled(view)
      assert [live] = text(view, "[data-testid=settings-knowledge-live]")
      assert live =~ "1 of 1 pieces (100%)"

      view |> element("[data-testid=settings-knowledge-turn-off]") |> render_click()
      assert view |> render() |> unmarked() =~ "Turn off concepts?"
      render_submit(view, "question_confirm", %{})
      settled(view)

      assert Spaces.live(ctx.site.id) == nil
      assert text(view, "[data-testid=settings-knowledge-state]") == ["Off: search by words"]
      Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, topic)
    end
  end

  describe "a model change while the old model cannot be called" do
    setup ctx do
      MishkaAutomation.Test.Knowledge.stub_embedder(ctx.site, [["refund"]])
      note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
      index!(ctx.site)
      %{live: space!(ctx, Spaces.live(ctx.site.id).id)}
    end

    defp space!(ctx, id), do: Ash.get!(KnowledgeSpace, id, tenant: ctx.site.id, authorize?: false)

    test "says that search goes by words until the new one is ready", ctx do
      for {model, said} <- [
            {ctx.live.model, "Search goes on with #{ctx.live.model} until"},
            {"gone.v1", "gone.v1 does not work now, so search goes by words until"}
          ] do
        ctx
        |> space!(ctx.live.id)
        |> Ash.Seed.update!(%{model: model})

        Spaces.forget(ctx.site.id)
        view = open(ctx.keeper_conn)
        see_cost(view, "concepts.v2")
        view |> element("[data-testid=settings-knowledge-start]") |> render_click()
        assert view |> render() |> unmarked() =~ said
      end
    end

    test "hides the old model's lines while the new one builds", ctx do
      Ash.Seed.update!(ctx.live, %{model: "gone.v1", failure: "It broke.", batch_held: "No room."})

      Spaces.forget(ctx.site.id)
      old = ~w(pick failure waits)

      shown? = fn view, name ->
        has_element?(
          view,
          "[data-testid=settings-knowledge-live] [data-testid=settings-knowledge-#{name}]"
        )
      end

      view = open(ctx.keeper_conn)
      for name <- old, do: assert(shown?.(view, name))

      see_cost(view, "concepts.v2")
      view |> element("[data-testid=settings-knowledge-start]") |> render_click()
      render_submit(view, "question_confirm", %{})
      settled(view)

      assert has_element?(view, "[data-testid=settings-knowledge-building]")
      for name <- old, do: refute(shown?.(view, name))
    end
  end

  test "Knowledge's spend is this month's, the number By model shows, never the model's total",
       ctx do
    space = MishkaAutomation.Test.Knowledge.stub_embedder(ctx.site, [["refund"]])
    Ash.Seed.update!(space, %{tokens: 49_379, cost: Decimal.new("0.0074")})
    Spaces.forget(ctx.site.id)

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      assert [live] = conn |> open() |> text("[data-testid=settings-knowledge-live]")
      assert live =~ "Knowledge this month $0.00, 0 calls"
      refute live =~ "so far" or live =~ "49,379"
    end

    usage!(ctx.site, kind: :knowledge, job: "knowledge.embed", cost: "1.25")
    usage!(ctx.site, kind: :knowledge, job: "knowledge.rerank", cost: "0.50")
    usage!(ctx.site, cost: "3")

    for {conn, person} <- [{ctx.master_conn, ctx.master}, {ctx.keeper_conn, ctx.keeper}] do
      assert %{cost: cost, calls: 2} =
               ctx.site.id
               |> Budgets.models(person)
               |> Map.fetch!(:parts)
               |> Enum.find(&(&1.kind == :knowledge))

      assert Decimal.equal?(cost, "1.75")
      assert [live] = conn |> open() |> text("[data-testid=settings-knowledge-live]")
      assert live =~ "Knowledge this month $1.75, 2 calls"
    end
  end

  test "a batch with no room says it waits and keeps what is embedded, until there is room",
       ctx do
    MishkaAutomation.Test.Knowledge.stub_embedder(ctx.site, [["refund"]])
    why = "Held: the site's budget of the month is spent."

    space =
      Ash.get!(KnowledgeSpace, Spaces.live(ctx.site.id).id,
        tenant: ctx.site.id,
        authorize?: false
      )

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      Ash.Seed.update!(space, %{batch_held: why})
      Spaces.forget(ctx.site.id)
      view = open(conn)

      assert text(view, "[data-testid=settings-knowledge-waits]") == [
               "Embedding waits, and keeps what it has done: #{why} It looks again every minute and goes on by itself once there is room."
             ]

      refute has_element?(view, "[data-testid=settings-knowledge-failure]")

      # The next batch that is let go clears it, and the open page follows.
      note!(ctx, title: "Refunds", text: "A refund takes fourteen days.")
      index!(ctx.site)
      topic = "automation:knowledge_space:#{ctx.site.id}:changed"
      Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)
      embed!(ctx.site)
      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic}
      settled(view)
      refute has_element?(view, "[data-testid=settings-knowledge-waits]")
      Phoenix.PubSub.unsubscribe(MishkaCmsCore.PubSub, topic)
    end
  end

  test "the model picked in the list reaches See what it costs, picked again too", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      picker = "#search-select-knowledge-embedding-0-model"
      form = element(view, "#knowledge-embedding-0-form")
      render_change(form, %{"form" => %{"embedder" => "test.stub"}})

      for _round <- 1..2 do
        view |> element(picker) |> render_hook("relation_focus", %{"filter" => "model"})
        view |> element("#{picker} [role=option][phx-value-id=concepts]") |> render_click()
      end

      assert view |> element("#{picker} input[type=hidden]") |> render() =~ ~s(value="concepts")

      # The button is pressed before the pick's redraw reaches the page: the form posts the
      # hidden input as it was, empty.
      render_submit(form, %{"form" => %{"embedder" => "test.stub", "model" => ""}})
      settled(view)

      refute render(view) =~ "Model is required"
      assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
      assert estimate =~ "concepts would embed 1 piece"
    end
  end

  test "See what it costs waits until a model is picked", ctx do
    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      picker = "#search-select-knowledge-embedding-0-model"
      button = "[data-testid=settings-knowledge-see-cost]"

      assert has_element?(view, button <> "[disabled]")

      view
      |> element("#knowledge-embedding-0-form")
      |> render_change(%{"form" => %{"embedder" => "test.stub"}})

      assert has_element?(view, button <> "[disabled]")

      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "model"})
      view |> element("#{picker} [role=option][phx-value-id=concepts]") |> render_click()

      refute has_element?(view, button <> "[disabled]")
    end
  end

  test "typing in Model narrows its list, and an exact typed id counts as the pick", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)

    on_provider!(ctx.site,
      actor: ctx.keeper,
      kind: "local",
      name: "Our box",
      base_url: "https://203.0.113.20:11434/v1"
    )

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      picker = "#search-select-knowledge-embedding-0-model"
      button = "[data-testid=settings-knowledge-see-cost]"
      form = element(view, "#knowledge-embedding-0-form")
      render_change(form, %{"form" => %{"embedder" => "test.stub"}})
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "model"})

      type = fn typed ->
        render_change(form, %{
          "_target" => ["_search_model"],
          "_search_model" => typed,
          "form" => %{"embedder" => "test.stub", "model" => ""}
        })
      end

      type.("v2")
      assert has_element?(view, "#{picker} [role=option][phx-value-id='concepts.v2']")
      refute has_element?(view, "#{picker} [role=option][phx-value-id=concepts]")
      assert has_element?(view, button <> "[disabled]")

      type.("concepts")
      refute has_element?(view, button <> "[disabled]")

      away = fn ->
        view |> element(picker) |> render_hook("relation_close_dropdown", %{"filter" => "model"})
      end

      picked = fn ->
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#{picker} input[type=hidden]")
        |> LazyHTML.attribute("value")
      end

      provider = "#search-select-knowledge-embedding-0-provider"
      render_change(form, %{"form" => %{"embedder" => "req_llm"}})
      view |> element(provider) |> render_hook("relation_focus", %{"filter" => "provider"})
      view |> element("#{provider} [role=option][phx-value-id=our-box]") |> render_click()

      render_change(form, %{
        "_target" => ["_search_model"],
        "_search_model" => "nomic-embed-text",
        "form" => %{"embedder" => "req_llm", "provider" => "our-box", "model" => ""}
      })

      away.()
      assert picked.() == ["nomic-embed-text"]
      refute has_element?(view, button <> "[disabled]")

      render_change(form, %{"form" => %{"embedder" => "test.stub"}})
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "model"})
      type.("concepts")
      away.()
      assert picked.() == ["concepts"]

      render_submit(form, %{
        "_search_model" => "",
        "form" => %{"embedder" => "test.stub", "model" => "concepts"}
      })

      settled(view)
      refute render(view) =~ "Model is required"
      assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
      assert estimate =~ "concepts would embed 1 piece"
    end
  end

  test "Reading files says which formats the server reads, and what to install for one it cannot",
       ctx do
    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)

      assert text(view, "[data-testid=settings-knowledge-reading-state]") == [
               "Every format is read"
             ]

      assert [rows] = text(view, "[data-testid=settings-knowledge-reading]")
      assert rows =~ "PDF Read"
      refute has_element?(view, "[data-testid=settings-knowledge-reading-off]")
    end

    :ok = plug_in(:knowledge_parsers, ToolLessParsers)

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      assert text(view, "[data-testid=settings-knowledge-reading-state]") == ["1 format is off"]
      assert [rows] = text(view, "[data-testid=settings-knowledge-reading]")
      assert rows =~ "Org files Off"

      assert text(view, "[data-testid=settings-knowledge-reading-off]") == [
               "Org files: Org reading is not set up on this server. Install org-tool."
             ]
    end
  end

  test "Cancel of a price puts the saved model back in the picker", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)

    view = open(ctx.keeper_conn)
    see_cost(view, "concepts")
    view |> element("[data-testid=settings-knowledge-start]") |> render_click()
    render_submit(view, "question_confirm", %{})
    settled(view)
    assert %{model: "concepts"} = Spaces.live(ctx.site.id)

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      assert picked_model(view) == ["concepts"]

      picker = "[data-testid=settings-knowledge-estimate-form] [id^=search-select-][id$=-model]"
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => "model"})
      view |> element("#{picker} [role=option][phx-value-id='concepts.v2']") |> render_click()

      view
      |> element("[data-testid=settings-knowledge-estimate-form] form")
      |> render_submit(%{"form" => %{"embedder" => "test.stub", "model" => ""}})

      settled(view)
      assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
      assert estimate =~ "concepts.v2 would embed"
      assert picked_model(view) == ["concepts.v2"]

      view |> element("[data-testid=settings-knowledge-estimate-cancel]") |> render_click()
      refute has_element?(view, "[data-testid=settings-knowledge-estimate]")
      assert picked_model(view) == ["concepts"]
      refute has_element?(view, "[data-testid=settings-knowledge-see-cost][disabled]")
    end
  end

  defp picked_model(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[id^=search-select-knowledge-embedding-][id$=-model] input[type=hidden]")
    |> LazyHTML.attribute("value")
  end

  test "a model the embedder does not offer is refused under Model, and nothing starts", ctx do
    view = open(ctx.keeper_conn)
    see_cost(view, "no-such-model")

    refute has_element?(view, "[data-testid=settings-knowledge-estimate]")
    assert render(view) =~ "Its embedder does not offer this model now."
    assert Spaces.live(ctx.site.id) == nil
  end

  test "the site's own providers that can embed are offered, each with its models", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)
    other = Factory.create_site!()

    stranger =
      Factory.create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    on_provider!(other,
      actor: stranger,
      kind: "openai",
      name: "Not ours",
      keys: ["sk-test-other"]
    )

    on_provider!(ctx.site, actor: ctx.keeper, kind: "openai", keys: ["sk-test-ours"])
    on_provider!(ctx.site, actor: ctx.keeper, kind: "anthropic", keys: ["sk-test-chat"])

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      form = element(view, "#knowledge-embedding-0-form")
      provider = "#search-select-knowledge-embedding-0-provider"
      model = "#search-select-knowledge-embedding-0-model"
      render_change(form, %{"form" => %{"embedder" => "req_llm"}})

      view |> element(provider) |> render_hook("relation_focus", %{"filter" => "provider"})
      assert text(view, "#{provider} [role=option]") == ["OpenAI"]
      view |> element("#{provider} [role=option][phx-value-id=openai]") |> render_click()

      view |> element(model) |> render_hook("relation_focus", %{"filter" => "model"})
      small = "#{model} [role=option][phx-value-id=text-embedding-3-small]"
      assert has_element?(view, small)
      refute has_element?(view, "#{model} [role=option][phx-value-id=gpt-4o]")
      view |> element(small) |> render_click()

      {_html, sources} =
        queries(fn ->
          render_change(form, %{
            "_target" => ["_search_model"],
            "_search_model" => "large",
            "form" => %{
              "embedder" => "req_llm",
              "provider" => "openai",
              "model" => "text-embedding-3-small"
            }
          })
        end)

      assert sources == []

      render_submit(form, %{
        "form" => %{
          "embedder" => "req_llm",
          "provider" => "openai",
          "model" => "text-embedding-3-small"
        }
      })

      settled(view)
      assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
      assert estimate =~ "text-embedding-3-small would embed 1 piece"
      assert estimate =~ "Cost under $0.0001"
    end

    for {params, sentence} <- [
          {%{"provider" => "not-ours", "model" => "text-embedding-3-small"},
           ~s(This site has no model provider "not-ours" now.)},
          {%{"provider" => "", "model" => "text-embedding-3-small"},
           "Pick one of this site's model providers."}
        ] do
      view = open(ctx.keeper_conn)

      view
      |> element("#knowledge-embedding-0-form")
      |> render_submit(%{"form" => Map.put(params, "embedder", "req_llm")})

      settled(view)
      assert text(view, "#knowledge-embedding-0-form") |> Enum.join() =~ sentence
      refute has_element?(view, "[data-testid=settings-knowledge-estimate]")
    end
  end

  test "with no provider that can embed the form says why, and hears one that is connected",
       ctx do
    on_provider!(ctx.site, actor: ctx.keeper, kind: "anthropic", keys: ["sk-test-chat"])
    views = for conn <- [ctx.master_conn, ctx.keeper_conn], do: open(conn)

    for view <- views do
      view
      |> element("#knowledge-embedding-0-form")
      |> render_change(%{"form" => %{"embedder" => "req_llm"}})

      assert [form] = text(view, "#knowledge-embedding-0-form")
      assert form =~ "No model provider of this site can embed."
      assert [without] = text(view, "[data-testid=settings-knowledge-without]")
      assert without =~ "Anthropic is connected, but has no model for search by meaning."
      assert without =~ "Open Anthropic"
      refute without =~ "another address"

      assert has_element?(
               view,
               "[data-testid=settings-knowledge-without] a[href='/admin/dashboard/automation/settings/providers/anthropic?tab=overview']"
             )

      assert has_element?(view, "[data-testid=settings-knowledge-see-cost][disabled]")
    end

    gateway = [
      actor: ctx.keeper,
      kind: "openai_compatible",
      name: "Our gateway",
      wire: :anthropic,
      base_url: "https://203.0.113.30/anthropic",
      keys: ["sk-test-gateway"]
    ]

    on_provider!(ctx.site, gateway)

    for view <- views do
      settled(view)
      assert [without] = text(view, "[data-testid=settings-knowledge-without]")
      assert without =~ "Anthropic and Our gateway are connected, but have no model for search"
      assert without =~ "type that address on its page: Replace the key, then More."
    end

    on_provider!(ctx.site, actor: ctx.keeper, kind: "openai", keys: ["sk-test-ours"])

    for view <- views do
      settled(view)
      assert [form] = text(view, "#knowledge-embedding-0-form")
      refute form =~ "No model provider of this site can embed."
      refute has_element?(view, "[data-testid=settings-knowledge-without]")
    end
  end

  describe "a provider that names no embedding model here" do
    setup ctx do
      row =
        on_provider!(ctx.site,
          actor: ctx.keeper,
          kind: "openai_compatible",
          name: "Two addresses",
          wire: :anthropic,
          base_url: "https://203.0.113.30/anthropic",
          embeds_url: "https://203.0.113.30/openai/v1",
          keys: ["sk-test-two"]
        )

      note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
      index!(ctx.site)
      %{row: row}
    end

    defp lists(status, body) do
      test = self()

      Req.Test.stub(KeyCheck, fn conn ->
        send(test, {:listed, conn.request_path})
        conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)
      end)
    end

    test "is asked once for its own list, whose model is picked, priced and kept", ctx do
      lists(200, %{
        "data" => [
          %{"id" => "our-chat", "type" => "chat"},
          %{"id" => "qwen3-embedding-8b", "name" => "Qwen3 8B", "type" => "embedding"},
          %{
            "id" => "vectors-1",
            "name" => "Vectors 1",
            "type" => "embedding",
            "limit" => %{"context" => 8192},
            "cost" => %{"text" => %{"input" => %{"price" => 2000}}}
          }
        ]
      })

      for conn <- [ctx.master_conn, ctx.keeper_conn] do
        view = open(conn)
        assert_received {:listed, "/openai/v1/models"}
        form = element(view, "#knowledge-embedding-0-form")
        pick = %{"embedder" => "req_llm", "provider" => ctx.row.slug, "model" => ""}
        model = "#search-select-knowledge-embedding-0-model"

        {_html, sources} = queries(fn -> render_change(form, %{"form" => pick}) end)
        assert sources == []
        view |> element(model) |> render_hook("relation_focus", %{"filter" => "model"})

        assert text(view, "#{model} [role=option]") == [
                 "Qwen3 8B (qwen3-embedding-8b)",
                 "Vectors 1 (vectors-1)"
               ]

        # What a browser says of the price is not heard.
        forged =
          Map.merge(pick, %{
            "model" => "vectors-1",
            "price_in" => "0",
            "context" => "1",
            "dimensions" => "7"
          })

        render_submit(form, %{"form" => forged})
        settled(view)
        assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
        assert estimate =~ "vectors-1 would embed 1 piece"
        refute estimate =~ "$0.0001"

        view |> element("[data-testid=settings-knowledge-start]") |> render_click()
        render_submit(view, "question_confirm", %{})
        settled(view)

        assert %{model: "vectors-1", settings: settings} = Spaces.live(ctx.site.id)
        assert settings == %{"provider" => ctx.row.slug, "price_in" => 2000.0, "context" => 8192}

        view |> element("[data-testid=settings-knowledge-turn-off]") |> render_click()
        render_submit(view, "question_confirm", %{})
        settled(view)

        # One whose vectors are larger than is kept is asked for the largest size with an index.
        large = %{pick | "model" => "qwen3-embedding-8b"}

        view
        |> element("[id^=knowledge-embedding-][id$=-form]")
        |> render_submit(%{"form" => large})

        settled(view)
        view |> element("[data-testid=settings-knowledge-start]") |> render_click()
        render_submit(view, "question_confirm", %{})
        settled(view)
        assert %{dimensions: 3072, settings: %{"dimensions" => 3072}} = Spaces.live(ctx.site.id)
        view |> element("[data-testid=settings-knowledge-turn-off]") |> render_click()
        render_submit(view, "question_confirm", %{})
        settled(view)
        refute_received {:listed, _again}
      end
    end

    test "that cannot be asked now takes the exact id of a model", ctx do
      lists(503, %{"error" => "busy"})

      capture_log(fn ->
        view = open(ctx.keeper_conn)

        view
        |> element("#knowledge-embedding-0-form")
        |> render_submit(%{
          "form" => %{
            "embedder" => "req_llm",
            "provider" => ctx.row.slug,
            "model" => "vectors-1"
          }
        })

        settled(view)
        assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
        assert estimate =~ "vectors-1 would embed 1 piece"
      end)
    end
  end

  test "a space kept with a connection's name opens, and says what to pick", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)
    space = MishkaAutomation.Test.Knowledge.space!(ctx.site, "test.stub", model: "concepts")

    # The row as it was written before a space named a provider; no action writes it now.
    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_knowledge_spaces SET embedder = 'req_llm', model = $2, settings = $3 WHERE id = $1",
      [
        Ecto.UUID.dump!(space.id),
        "openai:text-embedding-3-small",
        %{"connection" => "OpenAI"}
      ]
    )

    usage!(ctx.site, kind: :knowledge, model: "openai:text-embedding-3-small", cost: "0.01")
    today = Calendar.strftime(Date.utc_today(), "%-d %b %Y")

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)

      assert text(view, "[data-testid=settings-knowledge-state]") == [
               "Not working"
             ]

      live = view |> element("[data-testid=settings-knowledge-live]") |> render()
      refute live =~ "Embeds with"
      assert live =~ "Embedded with"
      assert live =~ "openai:text-embedding-3-small"

      assert text(view, "[data-testid=settings-knowledge-pick]") == [
               "No model provider is picked for this model, so it embeds nothing now and search goes by words. Pick one under \"Change the model\", or turn it off. It last answered on #{today}."
             ]

      assert has_element?(view, "[data-testid=settings-knowledge-pick-another]")

      assert has_element?(view, "[data-testid=settings-knowledge-see-cost][disabled]")
    end
  end

  test "with the reranker off, its form waits for Turn on and never blocks the embeddings", ctx do
    note!(ctx, title: "Refund policy", text: "A refund takes fourteen days.")
    index!(ctx.site)

    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      refute has_element?(view, "#knowledge-reranker-0-form")
      refute has_element?(view, "[data-testid=settings-knowledge-reranker-save]")
      assert has_element?(view, "[data-testid=settings-knowledge-reranker-turn-on]")

      see_cost(view, "concepts")
      refute render(view) =~ "Model is required"
      assert [estimate] = text(view, "[data-testid=settings-knowledge-estimate]")
      assert estimate =~ "concepts would embed 1 piece"

      view |> element("[data-testid=settings-knowledge-start]") |> render_click()
      render_submit(view, "question_confirm", %{})
      settled(view)

      assert %{model: "concepts"} = Spaces.live(ctx.site.id)
      assert Reranker.site(ctx.site.id) == nil
      refute render(view) =~ "Model is required"

      view |> element("[data-testid=settings-knowledge-turn-off]") |> render_click()
      render_submit(view, "question_confirm", %{})
      settled(view)
    end
  end

  test "a half-filled pick is not left without asking, and Cancel lets it go", ctx do
    view = open(ctx.keeper_conn)
    view |> element("[data-testid=settings-knowledge-reranker-turn-on]") |> render_click()

    view
    |> element("#knowledge-reranker-1-form, #knowledge-reranker-0-form")
    |> render_change(%{"form" => %{"reranker" => "test.stub", "model" => "order"}})

    settled(view)
    Leaving.leave(view, "/admin/dashboard/automation")
    assert Leaving.asks?(view)
    render_click(view, "question_cancel", %{})

    view |> element("[data-testid=settings-knowledge-reranker-cancel]") |> render_click()
    settled(view)
    refute Leaving.armed?(view)
  end

  test "Turn on without a model is refused under the reranker's Model alone, and Cancel closes it",
       ctx do
    view = open(ctx.keeper_conn)
    view |> element("[data-testid=settings-knowledge-reranker-turn-on]") |> render_click()

    params = %{"form" => %{"reranker" => "test.stub", "model" => "", "connection" => ""}}
    view |> element("#knowledge-reranker-1-form") |> render_submit(params)
    settled(view)

    assert [reranker] = text(view, "[data-testid=settings-knowledge-reranker]")
    assert reranker =~ "Model is required"
    assert [embeddings] = text(view, "[data-testid=settings-knowledge-embeddings]")
    assert has_element?(view, "section#settings-knowledge-embeddings")
    refute embeddings =~ "is required"
    assert Reranker.site(ctx.site.id) == nil

    view |> element("[data-testid=settings-knowledge-reranker-cancel]") |> render_click()
    refute has_element?(view, "#knowledge-reranker-2-form")
    refute render(view) =~ "Model is required"
    assert has_element?(view, "[data-testid=settings-knowledge-reranker-turn-on]")
  end

  test "a reranker is picked with its model, then turned off after a question", ctx do
    for conn <- [ctx.master_conn, ctx.keeper_conn] do
      view = open(conn)
      assert text(view, "[data-testid=settings-knowledge-reranker-state]") == ["Off"]
      view |> element("[data-testid=settings-knowledge-reranker-turn-on]") |> render_click()

      params = %{"form" => %{"reranker" => "test.stub", "model" => "prefer", "connection" => ""}}
      form = element(view, "#knowledge-reranker-1-form")
      render_change(form, params)
      render_submit(form, params)
      settled(view)

      assert %{key: "test.stub", model: "prefer"} = Reranker.site(ctx.site.id)
      assert text(view, "[data-testid=settings-knowledge-reranker-state]") == ["On: prefer"]
      assert text(view, "[data-testid=settings-knowledge-reranker-save]") == ["Save the reranker"]

      view |> element("[data-testid=settings-knowledge-reranker-off]") |> render_click()
      assert render(view) =~ "Turn the reranker off?"
      render_submit(view, "question_confirm", %{})
      settled(view)

      assert Reranker.site(ctx.site.id) == nil
      assert text(view, "[data-testid=settings-knowledge-reranker-state]") == ["Off"]
      refute has_element?(view, "[data-testid=settings-knowledge-reranker-save]")
      assert has_element?(view, "[data-testid=settings-knowledge-reranker-turn-on]")
    end
  end

  describe "Model for voice notes" do
    setup ctx do
      on_exit(fn -> MishkaCmsCore.Settings.put(VoiceModel.key(), %{}, site_id: ctx.site.id) end)
      on_provider!(ctx.site, actor: ctx.keeper, kind: "openai", keys: ["sk-test-voice"])
      :ok
    end

    defp offered(view, field) do
      picker = "#search-select-knowledge-voice-1-#{field}"
      view |> element(picker) |> render_hook("relation_focus", %{"filter" => field})

      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#{picker} [role=option]")
      |> LazyHTML.attribute("phx-value-id")
    end

    test "is off until a person picks one and sees what it costs, then is turned off after a question",
         ctx do
      for conn <- [ctx.master_conn, ctx.keeper_conn] do
        view = open(conn)
        assert text(view, "[data-testid=settings-knowledge-voice-state]") == ["Off"]
        refute has_element?(view, "[data-testid=settings-knowledge-voice-save]")
        view |> element("[data-testid=settings-knowledge-voice-turn-on]") |> render_click()

        form = element(view, "#knowledge-voice-1-form")
        assert offered(view, "provider") == ["openai"]
        render_change(form, %{"form" => %{"provider" => "openai"}})
        assert "gpt-transcribe" in offered(view, "model")

        picked = %{"provider" => "openai", "model" => "gpt-transcribe"}
        render_change(form, %{"form" => Map.put(picked, "price_minute", "")})
        assert [unpriced] = text(view, "[data-testid=settings-knowledge-voice]")
        assert unpriced =~ "the price list has none for speech"

        render_change(form, %{"form" => Map.put(picked, "price_minute", "0.0045")})
        assert [priced] = text(view, "[data-testid=settings-knowledge-voice]")
        assert priced =~ "A recording of 10 minutes costs about $0.045"

        render_submit(form, %{"form" => Map.put(picked, "price_minute", "-1")})
        settled(view)
        assert VoiceModel.site(ctx.site.id) == nil

        render_submit(form, %{"form" => Map.put(picked, "price_minute", "0.0045")})
        settled(view)

        assert %{model: "gpt-transcribe", price_minute: 0.0045} = VoiceModel.site(ctx.site.id)

        assert text(view, "[data-testid=settings-knowledge-voice-state]") == [
                 "On: gpt-transcribe"
               ]

        assert has_element?(view, "#knowledge-voice-2-form input[value='0.0045']")

        view |> element("[data-testid=settings-knowledge-voice-off]") |> render_click()
        assert render(view) =~ "Turn the model for voice notes off?"
        render_submit(view, "question_confirm", %{})
        settled(view)

        assert VoiceModel.site(ctx.site.id) == nil
        assert text(view, "[data-testid=settings-knowledge-voice-state]") == ["Off"]
      end
    end

    test "offers what a server of the site's own has, but a model that chats or is off", ctx do
      own =
        on_provider!(ctx.site,
          actor: ctx.keeper,
          kind: "local",
          name: "Whisper here",
          base_url: "http://localhost:4998/v1"
        )

      model = fn id, more ->
        [
          provider_id: own.id,
          model_id: id,
          name: id,
          added_by_hand?: true,
          actor: ctx.keeper,
          tenant: ctx.site.id
        ]
        |> Keyword.merge(more)
        |> Generator.model()
        |> Generator.generate()
      end

      model.("base.en", [])
      "chats" |> model.([]) |> Generator.conformed()

      "stopped"
      |> model.([])
      |> Ash.Changeset.for_update(:update, %{off: true}, actor: ctx.keeper, tenant: ctx.site.id)
      |> Ash.update!()

      view = open(ctx.keeper_conn)
      view |> element("[data-testid=settings-knowledge-voice-turn-on]") |> render_click()
      form = element(view, "#knowledge-voice-1-form")
      render_change(form, %{"form" => %{"provider" => own.slug}})
      assert offered(view, "model") == ["base.en"]

      render_submit(form, %{"form" => %{"provider" => own.slug, "model" => "base.en"}})
      settled(view)
      assert %{model: "base.en"} = VoiceModel.site(ctx.site.id)

      # An id it does not have as a row is still taken as typed.
      picked = %{"provider" => own.slug, "model" => "large-v3", "price_minute" => nil}
      assert :ok = VoiceModel.pick(ctx.keeper, ctx.site.id, picked)
    end

    test "one that is turned on elsewhere shows at once, and leaves another site's off", ctx do
      view = open(ctx.keeper_conn)

      picked = %{"provider" => "openai", "model" => "gpt-transcribe", "price_minute" => nil}
      assert :ok = VoiceModel.pick(ctx.keeper, ctx.site.id, picked)
      settled(view)

      assert text(view, "[data-testid=settings-knowledge-voice-state]") == ["On: gpt-transcribe"]
      assert VoiceModel.site(Factory.create_site!().id) == nil

      assert {:error, sentence} =
               VoiceModel.pick(ctx.keeper, ctx.site.id, %{picked | "model" => "gpt-5"})

      assert unmarked(sentence) =~ ~s(has no model "gpt-5" that writes out speech)
      assert {:error, _refused} = VoiceModel.off(ctx.site_admin, ctx.site.id)
      assert %{model: "gpt-transcribe"} = VoiceModel.site(ctx.site.id)
    end
  end

  test "an admin who reads Knowledge but not Automation's settings cannot price or pick", ctx do
    actor = ctx.site_admin

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.Knowledge.Page.EmbeddingForm
             |> Ash.Changeset.for_create(:estimate, %{embedder: "test.stub", model: "concepts"},
               actor: actor
             )
             |> Ash.create()

    assert {:error, _refused} =
             MishkaAutomation.Knowledge.Page.RerankerForm
             |> Ash.Changeset.for_create(:pick, %{reranker: "test.stub", model: "prefer"},
               actor: actor
             )
             |> Ash.create()

    assert {:error, _refused} =
             MishkaAutomation.Knowledge.Page.VoiceForm
             |> Ash.Changeset.for_create(:pick, %{provider: "openai", model: "gpt-transcribe"},
               actor: actor
             )
             |> Ash.create()

    assert Reranker.site(ctx.site.id) == nil
    assert VoiceModel.site(ctx.site.id) == nil
  end
end
