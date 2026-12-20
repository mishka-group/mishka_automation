# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.KnowledgePrechecks do
  @moduledoc """
  Knowledge's answers on the core's `"agent:prechecks"` (`MishkaCmsCore.Agent.Prechecks`): what a
  note's add (`MishkaAutomation.KnowledgeNote :add`, `:master_add`, the hub's `knowledge.save`)
  certainly refuses, said before a person is asked to approve the call, so nobody approves a save
  that then fails.

    * The input as the add reads it: the note built with it as the caller on the call's site
      (`Ash.Changeset.for_create/4`, which runs no hook and writes nothing): a field it does not
      take, a missing title, no text, link or file, a memory id that is no id, each in the
      words the add itself answers.
    * The memory it names: one of the call's site, and not a linked system's, which reads its
      pages where they are and keeps no notes (one read). No memory is no refusal: an agent's
      note with none goes to its person's notebook
      (`MishkaAutomation.Resources.Changes.KnowledgeNoteSave`).

  Who may write the memory is left to the add's own policies, which judge the call when it runs.

  A source's add (`MishkaAutomation.KnowledgeSource :add`, `:master_add`, the hub's
  `knowledge.add_source`) is refused before its card when its source's own check refuses its
  address or folder, such as an address inside a private network
  (`MishkaAutomation.Resources.Changes.KnowledgeSourceAdd.refusal/1`, no read).
  """
  use MishkaInstaller.Event.Hook, event: "agent:prechecks", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Knowledge.Systems
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, KnowledgeSource}
  alias MishkaAutomation.Resources.Changes.KnowledgeSourceAdd

  @adds [:add, :master_add]

  @impl true
  def call(%{resource: KnowledgeNote, action: action, refused: nil, site_id: site_id} = data)
      when action in @adds and is_binary(site_id),
      do: {:reply, %{data | refused: refused(data)}}

  def call(%{resource: KnowledgeSource, action: action, refused: nil, site_id: site_id} = data)
      when action in @adds and is_binary(site_id) do
    refused =
      KnowledgeSource
      |> Ash.Changeset.for_create(:add, data.input, actor: data.actor, tenant: site_id)
      |> case do
        %{valid?: false, errors: errors} -> AshAi.Tool.Errors.format(errors)
        changeset -> KnowledgeSourceAdd.refusal(changeset)
      end

    {:reply, %{data | refused: refused}}
  end

  def call(data), do: {:reply, data}

  defp refused(%{input: input, site_id: site_id, actor: actor}) do
    KnowledgeNote
    |> Ash.Changeset.for_create(:add, input, actor: actor, tenant: site_id)
    |> case do
      %{valid?: false, errors: errors} -> AshAi.Tool.Errors.format(errors)
      changeset -> memory(Ash.Changeset.get_attribute(changeset, :memory_id), site_id)
    end
  end

  defp memory(nil, _site_id), do: nil

  defp memory(memory_id, site_id) do
    KnowledgeMemory
    |> Ash.Query.filter(id == ^memory_id)
    |> Ash.Query.select([:id, :system])
    |> Ash.read_one(tenant: site_id, authorize?: false)
    |> case do
      {:ok, %KnowledgeMemory{system: system}} ->
        if Systems.linked?(system),
          do:
            "memory_id: " <>
              gettext("This memory reads its pages where they are, so it keeps no notes.")

      _none ->
        "memory_id: " <> gettext("This memory is not on this site.")
    end
  end
end
