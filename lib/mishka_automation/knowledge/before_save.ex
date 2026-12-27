# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.BeforeSave do
  @moduledoc """
  The checks before a note is kept, asked by every add and edit of a
  `MishkaAutomation.KnowledgeNote` (`MishkaAutomation.Resources.Changes.KnowledgeNoteSave`), in
  the action's transaction, once the memory is read:

    1. **The memory**: a note an agent or a workflow writes waits for a person while the memory
       says so (`bot_notes_wait`). One its own person read on its card and said yes to (`agreed`)
       waits for nobody more.
    2. **Plugins**, on the mishka_installer event `"knowledge:note:before_save"`, in priority
       order, with `%{note:, text:, memory:, writer:, through:, site_id:, hold: false, refuse: nil,
       reason: nil}`. `note` is the note's fields as they will be kept (title, kind, scope, its
       ids, source, summary, tags, language, end date), `text` the version's text and `through`
       `:person`, `:agent` (the MCP hub) or `:workflow` (a run). A plugin holds the note for a person (`hold: true` and a `reason`)
       or refuses it with a sentence in `refuse`:

           defmodule MyExtension.Knowledge.NoPrices do
             use MishkaInstaller.Event.Hook, event: "knowledge:note:before_save", initial: %{priority: 50}

             @impl true
             def call(%{note: %{tags: tags}} = data) do
               if "price" in tags,
                 do: {:reply, %{data | hold: true, reason: "A price note waits for the shop's owner."}},
                 else: {:reply, data}
             end
           end

       The safe side wins when a plugin cannot judge: an event whose plugins cannot run, or one
       that raises, holds the note.

  A held note is kept in `:needs_approval`, with its reason, and asks to be shared
  (`MishkaAutomation.KnowledgeShareRequest`, origin `:held`) until a person who may share notes
  approves it or keeps it narrow (#235).

  ## Telemetry

  `[:mishka_cms, :automation_knowledge, :note, :held]`, `%{count: 1}`, with `:site_id`,
  `:memory_id` and `:reason` (`:bot_notes_wait`, `:plugin`, `:plugin_failed`). No event carries
  the note's title, text or the writer's name.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaInstaller.Event.Hook

  @event MishkaAutomation.Events.knowledge_note_before_save()
  @held [:mishka_cms, :automation_knowledge, :note, :held]

  @typedoc "What the checks answer: keep it, hold it with a sentence, or refuse it with one."
  @type answer :: :keep | {:hold, String.t()} | {:refuse, String.t()}

  @doc ~s(The installer event plugins hold or refuse on, for `plug_in/2` and the guide: `"knowledge:note:before_save"`.)
  @spec event() :: String.t()
  def event, do: @event

  @doc "What a hold is told on, for a test's `watch_telemetry/1` and a dashboard's metric."
  @spec held_event() :: [atom()]
  def held_event, do: @held

  @doc """
  What a note that was just kept says of itself, for the step, the script or the agent that kept it:
  whether a person comes first (`true`) or search finds it (`false`).
  """
  @spec said(boolean()) :: String.t()
  def said(true),
    do: gettext("Kept. A person has to share it first: until then search does not find it.")

  def said(false), do: gettext("Kept. Search finds it.")

  @doc "`said/1` of a note that waits and is one person's own: only they let it be found."
  @spec said_own() :: String.t()
  def said_own,
    do:
      gettext(
        "Kept for your person alone, and it waits for one look of theirs: on the note's page they pick Only me, or archive it. Until then search does not find it, so tell them."
      )

  @doc """
  What becomes of a note about to be kept: `data` is `%{note:, text:, memory:, writer:,
  through:, agreed:}`, `agreed` true for an agent's note its own person said yes to.
  """
  @spec check(map()) :: answer()
  def check(%{memory: memory, through: through} = data) do
    {agreed?, data} = Map.pop(data, :agreed, false)
    data = Map.merge(data, %{site_id: memory.site_id, hold: false, refuse: nil, reason: nil})

    case {through, memory.bot_notes_wait and not agreed?} do
      {:agent, true} ->
        held(memory, :bot_notes_wait, gettext("A note from an agent waits for a person."))

      {:workflow, true} ->
        held(memory, :bot_notes_wait, gettext("A note from a workflow waits for a person."))

      _person ->
        @event |> Hook.call(data, cannot_run: :cannot_run, raised: :raised) |> answer(memory)
    end
  end

  defp answer(%{refuse: refuse}, _memory) when is_binary(refuse) and refuse != "",
    do: {:refuse, refuse}

  defp answer(%{hold: true} = data, memory),
    do: held(memory, :plugin, data[:reason] || gettext("A plugin holds this note for a person."))

  defp answer(failed, memory) when failed in [:cannot_run, :raised],
    do: held(memory, :plugin_failed, gettext("A check on notes could not run; a person decides."))

  defp answer(_keep, _memory), do: :keep

  defp held(memory, reason, sentence) do
    :telemetry.execute(@held, %{count: 1}, %{
      site_id: memory.site_id,
      memory_id: memory.id,
      reason: reason
    })

    {:hold, sentence}
  end
end
