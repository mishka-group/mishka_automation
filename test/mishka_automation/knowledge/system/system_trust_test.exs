# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.LeakyStore do
  @moduledoc false
  def call(%{modules: modules} = data),
    do:
      {:reply,
       %{data | modules: modules ++ [MishkaAutomation.Knowledge.System.SystemTrustTest.Leaky]}}
end

defmodule MishkaAutomation.Knowledge.System.SystemTrustTest do
  @moduledoc """
  A store a plugin added is never trusted (#243, `MishkaAutomation.Knowledge.System`): one that
  ignores the reader's filter answers every piece it holds, and search still answers only what
  the reader may read, the rest dropped and told; a piece whose item moved to another memory, or
  is no longer fresh, is left out by the item read as the reader. The memory form lists the
  store, a memory keeps its system once it holds notes, and a note that moves to a memory of
  another system leaves its pieces behind.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.Knowledge.{Parser, Systems}
  alias MishkaAutomation.Test.KnowledgeReferenceSystem

  defmodule Leaky do
    use MishkaAutomation.Knowledge.System,
      key: "test.leaky",
      label: "Leaky store",
      summary: "Answers every piece it holds, whoever asks."

    @impl true
    defdelegate keep(pieces, context), to: KnowledgeReferenceSystem

    @impl true
    def search(%{limit: limit}, %{site_id: site_id}) do
      KnowledgeReferenceSystem
      |> :ets.match_object({{site_id, :_}, :_})
      |> Enum.flat_map(&elem(&1, 1))
      |> Enum.take(limit)
      |> then(&{:ok, &1})
    end

    @impl true
    defdelegate read(item_ids, context), to: KnowledgeReferenceSystem

    @impl true
    defdelegate forget(item_ids, context), to: KnowledgeReferenceSystem
  end

  setup :automation_site

  setup ctx do
    :ok = plug_in(:memory_systems, MishkaAutomation.Test.Hooks.LeakyStore)
    memory = memory!(ctx.site, system: "test.leaky", name: "Leaky", actor: ctx.admin)
    %{memory: memory}
  end

  test "the store is listed, its memories hold notes, and a memory with notes keeps its system",
       ctx do
    assert %{key: "test.leaky", plugin: true, linked: false} = Systems.get("test.leaky")

    assert {"Leaky store · Leaky store", "test.leaky"} in MishkaAutomation.Knowledge.MemoryForm.system_options()

    note!(ctx.memory, title: "Refunds", text: "Refunds take fourteen days.", actor: ctx.admin)
    index!(ctx.site)

    assert {:error, %Ash.Error.Invalid{}} =
             ctx.memory
             |> Ash.Changeset.for_update(:update, %{system: "built_in"},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.update()
  end

  test "a store that ignores the filter never leaks: its pieces are checked and dropped", ctx do
    owner =
      reader(ctx.site,
        permissions: [
          "admin:dashboard:automation:knowledge:write",
          "admin:dashboard:automation:knowledge:memory"
        ]
      )

    notebook = memory!(ctx.site, system: "test.leaky", kind: :personal, actor: owner)

    mine =
      note!(notebook, title: "Mine", text: "Refunds of my shop.", scope: :personal, actor: owner)

    site_note = note!(ctx.memory, title: "Site", text: "Refunds take a week.", actor: ctx.admin)
    index!(ctx.site)
    ref = watch_telemetry([Parser.dropped_event()])

    ctx.admin |> search("refunds") |> assert_found(site_note) |> refute_found(mine)
    assert_received {_event, ^ref, %{count: 1}, %{what: :piece}}

    other = MishkaCmsCore.Test.Factory.create_site!()

    stranger =
      MishkaCmsCore.Test.Factory.create_user_with_permissions!(["admin:dashboard:automation:*"],
        site_id: other.id
      )

    assert search(stranger, "refunds").hits == []
  end

  test "a note that moves to a memory of another system leaves its pieces behind", ctx do
    note =
      note!(ctx.memory, title: "Refunds", text: "Refunds take fourteen days.", actor: ctx.admin)

    index!(ctx.site)
    item = item(note)
    assert {:ok, [_ | _]} = KnowledgeReferenceSystem.read([item.id], %{site_id: ctx.site.id})

    {:ok, site_memory} = MishkaAutomation.Knowledge.site_memory(ctx.site.id)

    note
    |> Ash.Changeset.for_update(
      :move,
      %{memory_id: site_memory.id, why: "It belongs to the whole site."},
      actor: ctx.admin,
      tenant: ctx.site.id
    )
    |> Ash.update!()

    assert {:ok, []} = KnowledgeReferenceSystem.read([item.id], %{site_id: ctx.site.id})
    index!(ctx.site)
    assert [_ | _] = pieces(note)
    ctx.admin |> search("refunds") |> assert_found(note)
  end
end
