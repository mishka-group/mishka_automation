# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.NoteMoveForm do
  @moduledoc """
  "Move the note to another memory" on the page of one note (#234): the memory, among those the
  person may add to, and why, saved through `MishkaAutomation.KnowledgeNote :move`
  (`:master_move` for a master), whose rule (`MishkaAutomation.Knowledge.NoteMove`) keeps a note
  where it is when the memory is wider and asks a person to share it there instead (#235): the
  answer says so (`asked`). Picking the memory it is in saves nothing. A person who keeps no
  notebook yet moves one to "My notebook" too, which the move makes.

  The page opens it with the note's `note_id` and its `memory_id` in its `defaults`; the answer is
  the note, its `note`, and whether it moved, `moved`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.NoteForm

  mishka_gervaz do
    form do
      identity do
        name :knowledge_note_move
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :move do
          fields [:memory_id, :why]
        end
      end

      fields do
        field :memory_id, :choice_cards do
          required true
          options &NoteForm.add_options/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Memory") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Runs that could read it in the old memory lose it. Moving to a wider memory is a kind of sharing, so it asks a person the same way, and the people who decide will read this note."
              )
            end
          end
        end

        field :why, :text do
          required true
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "Why") end
            placeholder fn -> dgettext("mishka_gervaz", "It belongs to the whole site") end
          end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :save do
      accept [:note_id, :memory_id, :why]
      manual MishkaAutomation.Knowledge.Page.NoteMoveForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note_id, :uuid, allow_nil?: false, public?: true
    attribute :memory_id, :uuid, allow_nil?: false, public?: true

    attribute :why, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 300]

    attribute :moved, :boolean, public?: true, default: false
    attribute :asked, :boolean, public?: true, default: false

    attribute :note, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.KnowledgeNote]
  end
end

defmodule MishkaAutomation.Knowledge.Page.NoteMoveForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.NoteMoveForm`: reads the note as the person on the page and,
  when another memory is picked, runs `:move` (`:master_move` for a master) with them as the
  actor; the memory it is in already answers the note as it is.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.KnowledgeNote

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :note_id)
    memory_id = Changeset.get_attribute(changeset, :memory_id)
    why = Changeset.get_attribute(changeset, :why)

    with {:ok, note} <- Ash.get(KnowledgeNote, id, actor: actor, tenant: actor.site_id),
         {:ok, memory_id} <- made(memory_id, note, actor),
         {:ok, tried?, after_move} <- move(note, memory_id, why, actor) do
      moved? = tried? and after_move.memory_id == memory_id

      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         note_id: id,
         memory_id: memory_id,
         moved: moved?,
         asked: tried? and not moved?,
         note: after_move
       })}
    end
  end

  # "My notebook" goes by the person's own id until they have one (`NoteForm.add_options/1`).
  defp made(id, note, %{id: id} = actor) do
    with {:ok, notebook} <- MishkaAutomation.Knowledge.notebook(actor, note.site_id),
         do: {:ok, notebook.id}
  end

  defp made(memory_id, _note, _actor), do: {:ok, memory_id}

  defp move(%{memory_id: memory_id} = note, memory_id, _why, _actor), do: {:ok, false, note}

  defp move(note, memory_id, why, actor) do
    with {:ok, moved} <-
           note
           |> Ash.Resource.put_metadata(:tenant, tenant(actor, note))
           |> Changeset.for_update(action(actor), %{memory_id: memory_id, why: why},
             actor: actor,
             tenant: tenant(actor, note)
           )
           |> Ash.update(),
         do: {:ok, true, moved}
  end

  defp action(%{site_id: nil}), do: :master_move
  defp action(_actor), do: :move

  defp tenant(%{site_id: nil}, _note), do: nil
  defp tenant(_actor, note), do: note.site_id
end
