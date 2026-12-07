# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.UseForm do
  @moduledoc """
  The form of "Use" on a card of the Templates page (#34, #108): the workflow's name (the
  template's filled in) and the template's questions, drawn as the setup's questions are
  (`MishkaAutomation.Template.Page.AnswersForm.keys/1`, checked live by its `Answers`
  validation). The resource has no table: `:use` makes the workflow with
  `MishkaAutomation.create_from_template/3` (`try: false`, a draft at level 1 with no sandbox
  try) and answers this form with the new workflow's id in `workflow_id`, so the page opens it in
  the builder. A name or an answer the workflow refuses stays under its field.

  The page opens it with `template` (the key), `site_id`, `actor`, `name` and `answers` in its
  `defaults`. Each change of the questions is handed to the page as the setup's are
  (`AnswersForm.changed/2`), so "Set up step by step" keeps what was typed.
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Page.AnswersForm

  mishka_gervaz do
    form do
      identity do
        name :template_use
      end

      source do
        actions do
          create :use
          read :read
        end

        access :update, false
      end

      fields do
        field :template, :hidden
        field :site_id, :hidden

        field :name, :text do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end

            description fn ->
              dgettext("mishka_gervaz", "The workflow's name, on its page and in the builder.")
            end
          end
        end

        field :answers, :key_map do
          live_errors true
          visible fn state -> Map.get(state.defaults, :asks?, true) end
          options fn state -> MishkaAutomation.Template.Page.AnswersForm.keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "A few questions") end
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Template.Page.AnswersForm.changed/2
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Create and open in the builder") end
          loading_label fn -> dgettext("mishka_gervaz", "Creating…") end
        end
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :use do
      description "Makes a draft at level 1 from a template, named as given, with no sandbox try."
      accept [:template, :site_id, :name, :answers]

      validate AnswersForm.Answers
      manual MishkaAutomation.Template.Page.UseForm.Made
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :template, :string, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, public?: true, constraints: [allow_empty?: true]
    attribute :answers, :map, public?: true, default: %{}
    attribute :workflow_id, :uuid, public?: true
  end

  defmodule Made do
    @moduledoc """
    The create of the use form: the workflow made from the template
    (`MishkaAutomation.create_from_template/3`), its id in `workflow_id` and its name as kept; its
    refusal as it is.
    """
    use Ash.Resource.ManualCreate

    alias Ash.Changeset

    @impl true
    def create(changeset, _opts, context) do
      params = %{
        name: Changeset.get_attribute(changeset, :name),
        answers: Changeset.get_attribute(changeset, :answers) || %{},
        try: false
      }

      case MishkaAutomation.create_from_template(
             Changeset.get_attribute(changeset, :template),
             params,
             actor: context.actor,
             tenant: Changeset.get_attribute(changeset, :site_id)
           ) do
        {:ok, workflow} ->
          changeset
          |> Changeset.force_change_attributes(%{workflow_id: workflow.id, name: workflow.name})
          |> Changeset.apply_attributes()

        {:error, error} ->
          {:error, error}
      end
    end
  end
end
