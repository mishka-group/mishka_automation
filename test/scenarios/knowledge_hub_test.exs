# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.KnowledgeHubTest do
  @moduledoc """
  An agent on the MCP hub, through its HTTP door (`/mcp/knowledge`), with an access key a site
  admin made: `knowledge.search` answers the site's own refund note and never another site's
  note of the same words, whichever host or key is tried; `knowledge.save` asks a person first,
  a person approves, `decision_status` keeps the note, and the memory's rule holds it for a
  person until its share request is approved; only then does the agent's search find it.

  The CMS is served on `localhost` and a second site on its own host, which the node caches, and
  the hub's tools are plugins on global events, so this module runs on its own.
  """

  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaAutomation.Test.Hub

  import MishkaAutomation.Test.Knowledge,
    only: [note!: 2, index!: 1, share_request: 1, decide_share: 3]

  alias MishkaAutomation.{HubCall, KnowledgeNote, Scope, Wait}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Install.Extensions

  @people ["admin:dashboard:automation:*", "admin:dashboard:automation:knowledge:write"]
  @words "A refund is paid within fourteen days of the request."

  setup :serve_localhost!

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(site.id)
    admin = create_user_with_permissions!(@people, site_id: site.id)
    approver = create_user_with_permissions!(@people, site_id: site.id)
    {:ok, memory} = MishkaAutomation.Knowledge.site_memory(site.id)
    ours = note!(memory, title: "Refund policy", text: @words, actor: approver)

    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(other.id)
    stranger = create_user_with_permissions!(@people, site_id: other.id)
    {:ok, their_memory} = MishkaAutomation.Knowledge.site_memory(other.id)
    theirs = note!(their_memory, title: "Refund policy", text: @words, actor: stranger)

    index!(site)

    key = hub_key!(group: "knowledge", read_only: false, actor: admin, tenant: site.id)

    %{
      admin: admin,
      approver: approver,
      memory: memory,
      ours: ours,
      other: other,
      stranger: stranger,
      theirs: theirs,
      token: key.__metadata__.token
    }
  end

  defp tool(token, name, input, host \\ "localhost") do
    host
    |> build_conn_for_host()
    |> call_hub(token, "knowledge", "tools/call", %{
      "name" => "call_tool",
      "arguments" => %{"input" => %{"name" => name, "arguments" => %{"input" => input}}}
    })
    |> answered()
  end

  defp status(token, call),
    do:
      "localhost"
      |> build_conn_for_host()
      |> call_hub(token, "knowledge", "tools/call", %{
        "name" => "decision_status",
        "arguments" => %{"input" => %{"call" => call}}
      })
      |> answered()

  defp answered(conn) do
    case hub_answer(conn) do
      {200, %{"content" => [%{"text" => text} | _rest]}} -> {200, JSON.decode!(text)}
      other -> other
    end
  end

  defp note_ids_on(site),
    do: KnowledgeNote |> Ash.read!(tenant: site.id, authorize?: false) |> Enum.map(& &1.id)

  defp search(token, query, host \\ "localhost"),
    do: tool(token, "knowledge.search", %{"query" => query}, host)

  defp note_ids(%{"result" => %{"hits" => hits}}),
    do: Enum.map(hits, &(&1["cite"]["note"] |> String.split("/") |> List.last()))

  test "knowledge.search answers its own site's note, never another site's of the same words",
       ctx do
    assert {200, %{"status" => "ok"} = answer} = search(ctx.token, "how long does a refund take")
    assert note_ids(answer) == [ctx.ours.id]

    assert [%{"title" => "Refund policy", "passages" => [@words]} = hit] =
             answer["result"]["hits"]

    assert hit["cite"]["note"] == Routes.knowledge_note_path(ctx.ours.id)
    refute JSON.encode!(answer) =~ ctx.theirs.id

    assert [%HubCall{group: "knowledge", tool: "knowledge.search", outcome: :ok}] =
             Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)

    assert {401, _refused} = search(ctx.token, "refund fourteen days", ctx.other.host)

    index!(ctx.other)

    their_key =
      hub_key!(group: "knowledge", actor: ctx.stranger, tenant: ctx.other.id).__metadata__.token

    assert {401, _refused} = search(their_key, "refund fourteen days")
    assert {200, theirs} = search(their_key, "refund fourteen days", ctx.other.host)
    assert note_ids(theirs) == [ctx.theirs.id]
  end

  test "knowledge.save asks a person, then keeps a note that waits as its memory says, and search finds it only once approved",
       ctx do
    assert ctx.memory.bot_notes_wait

    input = %{
      "memory_id" => ctx.memory.id,
      "title" => "Refunds to a closed card",
      "text" => "A refund to a closed card goes back as store credit.",
      "scope" => "site"
    }

    assert {200, %{"status" => "asked", "call" => call, "card" => card_id}} =
             tool(ctx.token, "knowledge.save", input)

    assert {200, %{"status" => "asked"}} = status(ctx.token, call)
    assert note_ids_on(ctx.site) == [ctx.ours.id], "nothing is kept before a person says yes"

    card = Ash.get!(Wait, card_id, tenant: ctx.site.id, authorize?: false)

    {:ok, _answered} =
      Scope.update(card, :answer, %{answer: %{"answer" => "approved"}}, ctx.approver)

    assert {200, %{"status" => "ok", "result" => %{"id" => id, "state" => "needs_approval"}}} =
             status(ctx.token, call)

    kept = Ash.get!(KnowledgeNote, id, tenant: ctx.site.id, authorize?: false)
    assert %{added_through: :agent, state: :needs_approval, memory_id: memory_id} = kept
    assert memory_id == ctx.memory.id

    index!(ctx.site)
    assert {200, held} = search(ctx.token, "refund closed card store credit")
    refute id in note_ids(held)

    request = share_request(kept)
    assert %{origin: :held, state: :open} = request
    assert {:ok, %{state: :approved}} = decide_share(request, "approved", ctx.approver)

    index!(ctx.site)
    assert {200, found} = search(ctx.token, "refund closed card store credit")
    assert id == hd(note_ids(found))

    assert {200, theirs} =
             search(
               hub_key!(group: "knowledge", actor: ctx.stranger, tenant: ctx.other.id).__metadata__.token,
               "refund closed card store credit",
               ctx.other.host
             )

    refute id in note_ids(theirs)
  end

  test "a read-only key is never given knowledge.save", ctx do
    read_only =
      hub_key!(group: "knowledge", read_only: true, actor: ctx.admin, tenant: ctx.site.id)

    assert {200, %{"errors" => [_refused | _more]}} =
             tool(read_only.__metadata__.token, "knowledge.save", %{
               "memory_id" => ctx.memory.id,
               "title" => "No",
               "text" => "Not kept.",
               "scope" => "site"
             })

    assert note_ids_on(ctx.site) == [ctx.ours.id]
  end
end
