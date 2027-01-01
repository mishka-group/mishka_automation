# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.PublishAsked do
  @moduledoc """
  What a person is asked before a publish, in the builder (`MishkaAutomation.Builder.PublishNote`) and on
  the workflow's page (`MishkaAutomation.Workflow.Page.PublishForm`): the note of what changed, which a model
  may write (`MishkaAutomationWeb.ChangeNoteWriter`), and who is told. Each has the field of the note
  itself, since one needs it and the other does not, in the words of this module, with the writer its page
  gives in the form's `defaults`.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  mishka_gervaz do
    form do
      source do
        actions do
          create :ask
          read :read
        end

        access :update, false
      end

      fields do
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

      validate string_length(:note, max: 160),
        message: dgettext_noop("mishka_gervaz", "At most 160 characters.")
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :note, :string, public?: true
    attribute :tell, :boolean, public?: true, default: true
  end

  @doc false
  def label, do: dgettext("mishka_gervaz", "What changed")

  @doc false
  def placeholder, do: dgettext("mishka_gervaz", "Adds the fix loop after the checks")

  @doc false
  def description,
    do: dgettext("mishka_gervaz", "Shown in the Versions tab and on the runs of this version.")

  @doc false
  def extra(state), do: %{writer: state.defaults[:writer]}
end
