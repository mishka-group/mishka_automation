# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PublishNote do
  @moduledoc """
  What the builder's stage asks before it publishes a workflow (#33, "Publish v{n}"): what
  changed, at most 160 characters, and whether the owner and the people who answer its cards are told
  (`MishkaAutomation.Workflow.PublishNotice`). Saving it writes nothing: its `after_save` hands both to
  the window that asked (`MishkaAutomationWeb.Builder.FormWindow.Publish`), which hands it to the
  builder, which runs its gates and `MishkaAutomation.Builder.Publishing.publish/3`.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Builder.Edits

  mishka_gervaz do
    form do
      identity do
        name :publish_note
      end

      source do
        actions do
          create :ask
          read :read
        end

        access :update, false
      end

      fields do
        field :note, :textarea do
          required true
          max_length 160

          ui do
            label fn -> dgettext("mishka_gervaz", "What changed") end
            placeholder fn -> dgettext("mishka_gervaz", "Adds the fix loop after the checks") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Shown in the Versions tab and on the runs of this version."
              )
            end
          end
        end

        field :tell, :toggle do
          default true

          ui do
            label fn ->
              dgettext("mishka_gervaz", "Tell the owner and the people who answer its cards")
            end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "In the bell of the admin, with the version and this note."
              )
            end
          end
        end
      end

      hooks do
        after_save &Edits.saved/2
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :ask do
      accept [:note, :tell]
      manual MishkaAutomation.Builder.PublishNote.Keep

      validate present(:note), message: dgettext_noop("mishka_gervaz", "Say what changed.")

      validate string_length(:note, max: 160),
        message: dgettext_noop("mishka_gervaz", "At most 160 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note, :string, public?: true
    attribute :tell, :boolean, public?: true, default: true
  end
end

defmodule MishkaAutomation.Builder.PublishNote.Keep do
  @moduledoc "The manual create of `MishkaAutomation.Builder.PublishNote`: what was given back, nothing written."
  use Ash.Resource.ManualCreate

  @impl true
  def create(changeset, _opts, _context) do
    note = changeset |> Ash.Changeset.get_attribute(:note) |> String.trim()
    tell = Ash.Changeset.get_attribute(changeset, :tell)
    {:ok, struct(changeset.resource, id: Ash.UUID.generate(), note: note, tell: tell)}
  end
end
