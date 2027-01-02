# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.EmbeddingsListedTest do
  @moduledoc """
  A provider's own list of the models that embed (`MishkaAutomation.AI.OnProvider.listed/2`): one
  call where the row embeds, signed with its first key, never to another host; what the list says of
  each model; and a list that cannot be read as a sentence and one line in the log.
  """
  use MishkaAutomation.Test.Case, async: true

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.Knowledge, only: [on_provider!: 2]

  alias MishkaAutomation.AI.Hooks.KeyCheck
  alias MishkaAutomation.AI.{OnProvider, Provider}
  alias MishkaAutomation.ModelProvider

  setup :automation_site

  # The shape OpenCode's public list answers in.
  @list %{
    "object" => "list",
    "data" => [
      %{"id" => "glm-5", "name" => "GLM 5", "type" => "chat"},
      %{
        "id" => "text-embedding-3-small",
        "name" => "Text Embedding 3 Small",
        "type" => "embedding",
        "limit" => %{"context" => 8192},
        "cost" => %{"text" => %{"input" => %{"price" => 0.02}}}
      }
    ]
  }

  defp row!(ctx, opts \\ []) do
    [
      actor: ctx.admin,
      kind: "openai_compatible",
      name: "Two addresses",
      wire: :anthropic,
      base_url: "https://93.184.215.30/anthropic",
      embeds_url: "https://93.184.215.30/openai/v1",
      headers: %{"x-region" => "eu-west"},
      keys: ["sk-test-first", "sk-test-second"]
    ]
    |> Keyword.merge(opts)
    |> then(&on_provider!(ctx.site, &1))
  end

  defp answers(status, body) do
    test = self()

    Req.Test.stub(KeyCheck, fn conn ->
      send(test, {:asked, conn.host, conn.request_path, Map.new(conn.req_headers)})
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)
    end)
  end

  test "is asked where the row embeds, with its first key and headers", ctx do
    answers(200, @list)

    assert {:ok,
            [
              %{
                id: "text-embedding-3-small",
                name: "Text Embedding 3 Small",
                price_in: 0.02,
                context: 8192,
                dimensions: 1536
              }
            ]} = OnProvider.listed(ctx.site.id, row!(ctx).slug)

    assert_received {:asked, "93.184.215.30", "/openai/v1/models",
                     %{"authorization" => "Bearer sk-test-first", "x-region" => "eu-west"}}

    refute_received {:asked, _host, _path, _headers}
  end

  test "a server with no key is asked with none", ctx do
    answers(200, %{"data" => [%{"id" => "nomic-embed-text"}, %{"id" => "our-chat"}]})

    box =
      row!(ctx,
        kind: "local",
        wire: nil,
        embeds_url: nil,
        base_url: "https://93.184.215.20/v1",
        keys: []
      )

    assert {:ok, [%{id: "nomic-embed-text", price_in: nil, context: nil}]} =
             OnProvider.listed(ctx.site.id, box.slug)

    assert_received {:asked, "93.184.215.20", "/v1/models", headers}
    refute Map.has_key?(headers, "authorization")
  end

  test "one that cannot be read is a sentence and one line in the log, without the key", ctx do
    slug = row!(ctx).slug
    answers(500, %{"error" => "sk-test-first is odd"})

    log =
      capture_log(fn ->
        assert {:error, sentence} = OnProvider.listed(ctx.site.id, slug)
        assert unmarked(sentence) == "The list of models of Two addresses could not be read now."
      end)

    assert log =~ "provider #{slug}, site #{ctx.site.id}, status 500"
    refute log =~ "sk-test"
    assert_received {:asked, _host, _path, _headers}
    refute_received {:asked, _host, _path, _headers}
  end

  test "a key is not sent to another host, and another site's provider is not asked", ctx do
    answers(200, @list)
    row = row!(ctx)

    row
    |> Ash.Changeset.for_update(:update, %{}, actor: ctx.admin, tenant: ctx.site.id)
    |> Ash.Changeset.force_change_attribute(:embeds_url, "https://93.184.215.99/v1")
    |> Ash.update!()

    assert {:error, _sentence} = OnProvider.listed(ctx.site.id, row.slug)
    assert {:error, _sentence} = OnProvider.listed(create_site!().id, row.slug)
    refute_received {:asked, _host, _path, _headers}
  end

  test "a list in any shape names only what it says plainly" do
    odd = [
      nil,
      "text-embedding",
      %{"id" => nil, "type" => "embedding"},
      %{"id" => String.duplicate("e", 201), "type" => "embedding"},
      %{"id" => "embed-looking-chat", "type" => "chat"},
      %{"id" => "e-1", "type" => "embedding", "name" => 5, "cost" => "free", "limit" => [1]},
      %{
        "id" => "e-2",
        "type" => "embeddings",
        "cost" => %{"text" => %{"input" => %{"price" => -1}}}
      }
    ]

    assert [
             %{id: "e-1", name: "e-1", price_in: nil, context: nil},
             %{id: "e-2", price_in: nil}
           ] = Provider.embedding_list(%{"data" => odd})

    for none <- [nil, "x", [], %{}, %{"data" => "x"}],
        do: assert(Provider.embedding_list(none) == [])

    # A size is the model's own, whoever serves it.
    assert [%{dimensions: 4096}] =
             Provider.embedding_list(%{"data" => [%{"id" => "qwen3-embedding-8b"}]})

    many = for n <- 1..300, do: %{"id" => "embed-#{n}"}
    assert length(Provider.embedding_list(%{"data" => many})) == 200
  end

  describe "the address a row embeds at" do
    test "is on the host of its own address, or the row is not saved", ctx do
      row = row!(ctx, embeds_url: nil)

      update = fn attrs ->
        row
        |> Ash.Changeset.for_update(:update, attrs, actor: ctx.admin, tenant: ctx.site.id)
        |> Ash.update()
      end

      for other <- [
            "https://93.184.215.99/v1",
            "https://93.184.215.30:8443/v1",
            "http://93.184.215.30/v1",
            "https://93.184.215.30.example.com/v1",
            "https://93.184.215.30@evil.example.com/v1",
            "//93.184.215.30/v1",
            "javascript:alert(1)"
          ] do
        assert {:error, %{errors: [%{field: :embeds_url}]}} = update.(%{embeds_url: other})
      end

      assert {:ok, %ModelProvider{embeds_url: "https://93.184.215.30/openai/v1"}} =
               update.(%{embeds_url: " https://93.184.215.30/openai/v1/ "})
    end

    test "moves with the row's own address, never left on the old host", ctx do
      row = row!(ctx)

      assert {:error, %{errors: [%{field: :embeds_url}]}} =
               row
               |> Ash.Changeset.for_update(
                 :update,
                 %{base_url: "https://93.184.215.99/anthropic"},
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
               |> Ash.update()
    end
  end
end
