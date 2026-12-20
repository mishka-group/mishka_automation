# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Page.NoteEditForm do
  @moduledoc """
  "Edit the note" on the page of one note (#234): its title, summary, text, tags, when it goes old
  by itself and what changed, saved through `MishkaAutomation.KnowledgeNote :edit` (`:master_edit`
  for a master on All sites) as the person on the page, so the note's policies decide. Saving keeps a new
  version and marks the older one old. A changed text is cut into pieces again by the note's
  index job, whose pieces are kept by hash, so a text left as it was cuts nothing new; the answer
  says whether it changed (`text_changed`). The design board's form has no text field: a person
  must be able to correct a note's text, so this one has it (FRICTION.md).

  The page opens it with the note's values in its `defaults`, and the number of the version it
  opened on (`opened_version`, hidden): when the note moved on since (an edit in another tab),
  the save is refused with a sentence on the form, which keeps what the person wrote. The answer
  is the note after the edit, its `note`, and whether its text changed, `text_changed`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.NoteForm

  mishka_gervaz do
    form do
      identity do
        name :knowledge_note_edit
      end

      source do
        actions do
          create :save
          read :read
        end

        access :update, false
      end

      groups do
        group :note do
          fields [:title, :summary, :text, :tag_line, :old_after, :what_changed, :opened_version]

          ui do
            columns 2
          end
        end
      end

      fields do
        field :opened_version, :hidden

        field :title, :text do
          required true
          max_length 90

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "Title") end
          end
        end

        field :summary, :textarea do
          required true
          max_length 600

          ui do
            span 2
            rows 4
            label fn -> dgettext("mishka_gervaz", "Summary") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "This is what a search shows and what a step reads first. One to three sentences."
              )
            end
          end
        end

        field :text, :textarea do
          required true
          max_length 200_000

          ui do
            span 2
            rows 8
            label fn -> dgettext("mishka_gervaz", "Text") end

            description fn ->
              dgettext("mishka_gervaz", "What a step reads in full. A changed text is cut again.")
            end
          end
        end

        field :tag_line, :text do
          max_length 300

          ui do
            label fn -> dgettext("mishka_gervaz", "Tags") end
            placeholder "cms, tenancy"
            description fn -> dgettext("mishka_gervaz", "Split with commas. At most 6.") end
          end
        end

        field :old_after, :select do
          default "never"
          options &NoteForm.old_after_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "It goes old by itself") end
            description fn -> dgettext("mishka_gervaz", "For facts that age, like prices.") end
          end
        end

        field :what_changed, :text do
          required true
          max_length 300

          ui do
            span 2
            label fn -> dgettext("mishka_gervaz", "What changed") end
            placeholder fn -> dgettext("mishka_gervaz", "Fixed the name of the plan") end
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
      accept [
        :note_id,
        :title,
        :summary,
        :text,
        :tag_line,
        :old_after,
        :what_changed,
        :opened_version
      ]

      validate MishkaAutomation.Knowledge.Page.NoteEditForm.Tags
      manual MishkaAutomation.Knowledge.Page.NoteEditForm.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note_id, :uuid, allow_nil?: false, public?: true

    attribute :title, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 90]

    attribute :summary, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 600]

    attribute :text, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 200_000, trim?: false]

    attribute :tag_line, :string, public?: true, constraints: [max_length: 300]
    attribute :old_after, :string, public?: true, constraints: [max_length: 10]

    attribute :what_changed, :string,
      allow_nil?: false,
      public?: true,
      constraints: [min_length: 1, max_length: 300]

    attribute :opened_version, :integer, public?: true, constraints: [min: 0]
    attribute :text_changed, :boolean, public?: true, default: false

    attribute :note, :struct,
      public?: true,
      constraints: [instance_of: MishkaAutomation.KnowledgeNote]
  end
end

defmodule MishkaAutomation.Knowledge.Page.NoteEditForm.Tags do
  @moduledoc ~s("At most 6 tags." on the tags of "Edit the note".)

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.NoteForm

  @impl true
  def validate(changeset, _opts, _context) do
    tags = changeset |> Ash.Changeset.get_attribute(:tag_line) |> NoteForm.tags()

    case length(tags) > NoteForm.max_tags() do
      true -> {:error, field: :tag_line, message: gettext("At most 6 tags.")}
      false -> :ok
    end
  end
end

defmodule MishkaAutomation.Knowledge.Page.NoteEditForm.Save do
  @moduledoc """
  Saves `MishkaAutomation.Knowledge.Page.NoteEditForm`: reads the note as the person on the page and
  runs `:edit` (`:master_edit` for a master) on it with them as the actor. Two reads: the note, and
  the text of the version it replaces, to tell whether the text changed.
  """

  use Ash.Resource.ManualCreate

  alias Ash.Changeset
  alias MishkaAutomation.Knowledge.{NoteForm, NotePage}
  alias MishkaAutomation.KnowledgeNote

  @impl true
  def create(changeset, _opts, %{actor: actor}) do
    id = Changeset.get_attribute(changeset, :note_id)

    input = %{
      title: Changeset.get_attribute(changeset, :title),
      summary: Changeset.get_attribute(changeset, :summary),
      tags: changeset |> Changeset.get_attribute(:tag_line) |> NoteForm.tags(),
      ends_at: changeset |> Changeset.get_attribute(:old_after) |> NoteForm.ends_at(),
      text: changeset |> Changeset.get_attribute(:text) |> String.replace("\r\n", "\n"),
      what_changed: Changeset.get_attribute(changeset, :what_changed),
      opened_version: Changeset.get_attribute(changeset, :opened_version)
    }

    with {:ok, note} <- Ash.get(KnowledgeNote, id, actor: actor, tenant: actor.site_id),
         before = NotePage.text(note, actor),
         {:ok, edited} <-
           note
           |> Ash.Resource.put_metadata(:tenant, tenant(actor, note))
           |> Changeset.for_update(action(actor), input,
             actor: actor,
             tenant: tenant(actor, note)
           )
           |> Ash.update() do
      {:ok,
       struct(changeset.resource, %{
         id: Ash.UUID.generate(),
         note_id: id,
         note: edited,
         text_changed: input.text != before
       })}
    end
  end

  defp action(%{site_id: nil}), do: :master_edit
  defp action(_actor), do: :edit

  defp tenant(%{site_id: nil}, _note), do: nil
  defp tenant(_actor, note), do: note.site_id
end
