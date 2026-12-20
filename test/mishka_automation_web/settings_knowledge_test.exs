# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.SettingsKnowledgeTest do
  @moduledoc """
  The Knowledge part of the Settings page (#236, #243), where the built-in system's drawer on
  Knowledge sends a person: a model for embeddings is picked, its cost read, started after a
  question, followed live while it embeds and turned off again; a reranker is picked and turned
  off. As a master with the site picked and as a site admin who keeps Automation's settings.
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Knowledge, only: [index!: 1, embed!: 1]

  alias MishkaAutomation.Knowledge.{Reranker, Spaces}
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
    %{keeper_conn: log_in(build_conn_for_host(), keeper)}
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
      assert estimate =~ "concepts would embed 1 piece, about 8 tokens."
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

      render_change(form, %{
        "_target" => ["_search_model"],
        "_search_model" => "ollama:nomic-embed-text",
        "form" => %{"embedder" => "req_llm", "model" => ""}
      })

      away.()
      assert picked.() == ["ollama:nomic-embed-text"]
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

    assert Reranker.site(ctx.site.id) == nil
  end
end
