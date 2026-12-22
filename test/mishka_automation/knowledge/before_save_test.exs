# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.BeforeSaveTest do
  @moduledoc """
  The checks before a note is kept (`MishkaAutomation.Knowledge.BeforeSave`, #230): a plugin on
  `"knowledge:note:before_save"` holds a note for a person or refuses it with a sentence, a
  plugin that raises holds it, an agent's note waits while its memory says so, and a person who
  shares approves a held note. Each hold is told through telemetry.
  """

  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge

  alias MishkaAutomation.{Knowledge, KnowledgeNote}
  alias MishkaAutomation.Knowledge.BeforeSave

  @moduletag :capture_log

  defmodule NoPrices do
    @moduledoc false
    def call(%{note: %{tags: tags}} = data) do
      if "price" in tags,
        do: {:reply, %{data | hold: true, reason: "A price note waits for the shop's owner."}},
        else: {:reply, data}
    end
  end

  defmodule NoSecrets do
    @moduledoc false
    def call(%{text: text} = data) do
      if text =~ "password",
        do: {:reply, :halt, %{data | refuse: "A note never keeps a password."}},
        else: {:reply, data}
    end
  end

  defmodule Broken do
    @moduledoc false
    def call(_data), do: raise("broken plugin")
  end

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    ref = watch_telemetry([BeforeSave.held_event()])
    %{memory: memory, ref: ref}
  end

  defp add(ctx, input, opts \\ []) do
    KnowledgeNote
    |> Ash.Changeset.for_create(
      :add,
      Map.merge(%{memory_id: ctx.memory.id, title: "A note"}, input),
      Keyword.merge([actor: ctx.admin, tenant: ctx.site.id], opts)
    )
    |> Ash.create()
  end

  test "a plugin holds a note for a person; one who shares approves it", ctx do
    :ok = plug_in(BeforeSave.event(), NoPrices)

    {:ok, note} = add(ctx, %{text: "Ten dollars.", tags: ["price"]})
    assert note.state == :needs_approval
    assert note.held_reason == "A price note waits for the shop's owner."

    memory_id = ctx.memory.id
    site_id = ctx.site.id

    assert_received {[:mishka_cms, :automation_knowledge, :note, :held], _ref, %{count: 1},
                     %{site_id: ^site_id, memory_id: ^memory_id, reason: :plugin}}

    {:ok, other} = add(ctx, %{text: "Open at nine."})
    assert other.state == :fresh

    writer = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.approve_note(note, actor: writer)

    sharer =
      reader(ctx.site,
        permissions: [
          "admin:dashboard:automation:knowledge",
          "admin:dashboard:automation:knowledge:share"
        ]
      )

    approved = MishkaAutomation.approve_note!(note, actor: sharer)
    assert approved.state == :fresh
    assert approved.held_reason == nil
  end

  test "a plugin refuses a note with its sentence, and nothing is kept", ctx do
    :ok = plug_in(BeforeSave.event(), NoSecrets)

    assert {:error, %Ash.Error.Invalid{} = error} = add(ctx, %{text: "The password is x."})
    assert Exception.message(error) =~ "A note never keeps a password."

    assert [] =
             MishkaAutomation.list_notes!(actor: ctx.admin, tenant: ctx.site.id)

    refute_received {[:mishka_cms, :automation_knowledge, :note, :held], _ref, _m, _meta}
  end

  test "a plugin that raises holds the note, the safe side", ctx do
    :ok = plug_in(BeforeSave.event(), Broken)

    {:ok, note} = add(ctx, %{text: "Anything."})
    assert note.state == :needs_approval

    assert_received {[:mishka_cms, :automation_knowledge, :note, :held], _ref, _m,
                     %{reason: :plugin_failed}}
  end

  test "an agent's note waits for a person while its memory says so, a person's does not", ctx do
    hub = [context: %{shared: %{hub: %{client_id: Ash.UUID.generate()}}}]

    {:ok, note} = add(ctx, %{text: "From an agent."}, hub)
    assert %{state: :needs_approval, added_through: :agent} = note
    assert note.held_reason == "A note from an agent waits for a person."

    assert_received {[:mishka_cms, :automation_knowledge, :note, :held], _ref, _m,
                     %{reason: :bot_notes_wait}}

    memory =
      MishkaAutomation.update_knowledge_memory!(ctx.memory, %{bot_notes_wait: false},
        actor: ctx.admin
      )

    {:ok, kept} = add(%{ctx | memory: memory}, %{text: "From an agent again."}, hub)
    assert %{state: :fresh, added_through: :agent} = kept

    edited = MishkaAutomation.edit_note!(kept, %{text: "A person's edit."}, actor: ctx.admin)
    assert edited.state == :fresh
  end
end
