# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EmbeddingHoldTest do
  @moduledoc """
  A plugin on `"knowledge:space:before_swap"` holds a whole space (#236): the old space stays
  live and search keeps answering from it, the sentence is kept on the waiting space, and once
  the plugin lets it go the next embed job swaps it. Sync: it plugs into a node-wide event.
  """

  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{Knowledge, KnowledgeSpace}
  alias MishkaAutomation.Knowledge.Embedding

  defmodule Gate do
    @moduledoc false
    def call(%{space: %{model: "concepts.v2"}} = data) do
      case :persistent_term.get({__MODULE__, :open}, false) do
        true -> {:reply, data}
        false -> {:reply, %{data | hold: "The new model waits for its eval."}}
      end
    end

    def call(data), do: {:reply, data}
  end

  setup :automation_site

  setup do
    :ok = plug_in(Embedding.before_swap_event(), Gate)
    on_exit(fn -> :persistent_term.erase({Gate, :open}) end)
    :ok
  end

  test "a held space waits beside the live one until the plugin lets it go", ctx do
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    concepts = [["refund", "money back"]]
    old = stub_embedder(ctx.site, concepts)

    note =
      note!(memory, title: "Refunds", text: "A refund takes fourteen days.", actor: ctx.admin)

    index!(ctx.site)
    embed!(ctx.site)

    new = stub_embedder(ctx.site, concepts, model: "concepts.v2")
    ref = watch_telemetry([Embedding.held_event(), Embedding.swapped_event()])
    embed!(ctx.site)

    assert_received {[:mishka_cms, :automation_knowledge, :space, :held], ^ref, %{count: 1},
                     %{space_id: id}}

    assert id == new.id
    refute_received {[:mishka_cms, :automation_knowledge, :space, :swapped], ^ref, _m, _meta}

    assert %{state: :building, held: "The new model waits for its eval."} =
             Ash.get!(KnowledgeSpace, new.id, tenant: ctx.site.id, authorize?: false)

    assert %{state: :live} =
             Ash.get!(KnowledgeSpace, old.id, tenant: ctx.site.id, authorize?: false)

    ctx.admin |> search("money back") |> assert_found(note)

    :persistent_term.put({Gate, :open}, true)
    embed!(ctx.site)

    assert_received {[:mishka_cms, :automation_knowledge, :space, :swapped], ^ref, _m,
                     %{space_id: ^id}}

    assert %{state: :live, held: nil} =
             Ash.get!(KnowledgeSpace, new.id, tenant: ctx.site.id, authorize?: false)
  end
end
