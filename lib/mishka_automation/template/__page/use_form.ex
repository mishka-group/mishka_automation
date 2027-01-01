# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Page.UseForm do
  @moduledoc """
  The form of "Use" on a card of the Templates page (#34, #108): the workflow's name (the
  template's filled in), its project (`projects`, those the person may add a workflow to; the one a
  template was saved for is picked) and the template's questions, drawn as the setup's questions are
  (`MishkaAutomation.Template.Page.AnswersForm.keys/1`, checked live by its `Answers`
  validation), and what to use in place of what the site lacks, such as another job of its AI steps
  (`instead`, `MishkaAutomation.Template.Need.keys/1`). The resource has no table: `:use` makes the workflow with
  `MishkaAutomation.create_from_template/3` (`try: false`, a draft with no sandbox
  try) and answers this form with the new workflow's id in `workflow_id`, so the page opens it in
  the builder. A name or an answer the workflow refuses stays under its field.

  Like every admin form of the CMS it runs a master's action for a master on All sites
  (`:master_use`, which makes the workflow with `MishkaAutomation.master_create_from_template/3`
  on the site picked) and the site's own for anyone else (`:use`, on their own site). The last
  field, Site, is a master's alone (`restricted`), whatever number of sites there is: with no site
  picked the form says so under the field and makes nothing.

  The page opens it with `template` (the key), `site_id` (the site picked so far, if any),
  `actor`, `name`, `project_id`, `projects`, `answers`, `instead` and `instead_keys` in its `defaults`. Each change of the questions is handed to the page as the setup's are
  (`AnswersForm.changed/2`), so "Set up step by step" keeps what was typed, and a pick of the site
  as `{:site_picked, UseForm, site_id}` (`changed/2`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.Template.Page.AnswersForm
  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  mishka_gervaz do
    form do
      identity do
        name :template_use
      end

      source do
        actions do
          create {:master_use, :use}
          read :read
        end

        access :update, false
      end

      fields do
        field :template, :hidden

        field :name, :text do
          required true

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end

            description fn ->
              dgettext("mishka_gervaz", "The workflow's name, on its page and in the builder.")
            end
          end
        end

        field :project_id, :select do
          mode :search
          visible fn state -> state.defaults[:projects] not in [nil, []] end
          options fn state -> state.defaults[:projects] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end

            description fn ->
              dgettext("mishka_gervaz", "The project decides who may see, run and change it.")
            end
          end
        end

        field :instead, :key_map do
          visible fn state -> state.defaults[:instead_keys] not in [nil, []] end
          options fn state -> state.defaults[:instead_keys] || [] end

          ui do
            label fn -> dgettext("mishka_gervaz", "What this site does not have yet") end
          end
        end

        field :answers, :key_map do
          live_errors true

          visible fn state ->
            Map.get(state.defaults, :asks?, true) and
              MishkaAutomation.Template.Page.AnswersForm.keys(state.defaults) != []
          end

          options fn state -> MishkaAutomation.Template.Page.AnswersForm.keys(state.defaults) end

          ui do
            label fn -> dgettext("mishka_gervaz", "A few questions") end
          end
        end

        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          display_field :name
          search_field :name
          mode :search
          required true
          restricted true
          show_on :create

          ui do
            label &SiteField.label/0
          end
        end
      end

      hooks do
        on_validate &MishkaAutomation.Template.Page.UseForm.changed/2
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Create and open in the builder") end
          loading_label fn -> dgettext("mishka_gervaz", "Creating…") end
        end
      end

      presentation do
        debounce 300
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :use do
      description "Makes a draft on the person's own site from a template, named as given, with no sandbox try."
      accept [:template, :name, :project_id, :answers, :instead]
      validate {TenantContext, require_master: false}
      validate AnswersForm.Answers
      manual MishkaAutomation.Template.Page.UseForm.Made
    end

    create :master_use do
      description "Makes a draft from a template on the site a master picks, named as given, with no sandbox try."
      accept [:template, :site_id, :name, :project_id, :answers, :instead]

      validate present(:site_id),
        message: dgettext_noop("mishka_gervaz", "Pick the site to make it on.")

      validate {TenantContext, require_master: true}
      validate AnswersForm.Answers
      manual MishkaAutomation.Template.Page.UseForm.Made
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :template, :string, allow_nil?: false, public?: true
    attribute :site_id, :uuid, public?: true
    attribute :name, :string, public?: true, constraints: [allow_empty?: true]
    attribute :project_id, :uuid, public?: true
    attribute :answers, :map, public?: true, default: %{}
    attribute :instead, :map, public?: true, default: %{}
    attribute :workflow_id, :uuid, public?: true
  end

  @doc """
  The form's `on_validate` hook: the questions typed so far (`AnswersForm.changed/2`) and a pick
  of the site (`MishkaAutomationWeb.Pickers.site_picked/2`) are handed to the page.
  """
  @spec changed(map(), map()) :: map()
  def changed(params, state) do
    params
    |> AnswersForm.changed(state)
    |> Pickers.site_picked(state)
  end

  defmodule Made do
    @moduledoc """
    The create of the use form: the workflow made from the template, its id in `workflow_id` and
    its name as kept; its refusal as it is. `:master_use` makes it with
    `MishkaAutomation.master_create_from_template/3` on the site picked, `:use` with
    `MishkaAutomation.create_from_template/3` on the person's own site.
    """
    use Ash.Resource.ManualCreate

    alias Ash.Changeset

    @impl true
    def create(changeset, _opts, context) do
      template = Changeset.get_attribute(changeset, :template)

      params = %{
        name: Changeset.get_attribute(changeset, :name),
        project_id: Changeset.get_attribute(changeset, :project_id),
        answers: Changeset.get_attribute(changeset, :answers) || %{},
        instead: Changeset.get_attribute(changeset, :instead) || %{},
        try: false
      }

      case make(changeset, template, params, context.actor) do
        {:ok, workflow} ->
          changeset
          |> Changeset.force_change_attributes(%{workflow_id: workflow.id, name: workflow.name})
          |> Changeset.apply_attributes()

        {:error, error} ->
          {:error, error}
      end
    end

    defp make(%{action: %{name: :master_use}} = changeset, template, params, actor) do
      site_params = Map.put(params, :site_id, Changeset.get_attribute(changeset, :site_id))
      MishkaAutomation.master_create_from_template(template, site_params, actor: actor)
    end

    defp make(changeset, template, params, actor),
      do:
        MishkaAutomation.create_from_template(template, params,
          actor: actor,
          tenant: changeset.tenant
        )
  end
end
