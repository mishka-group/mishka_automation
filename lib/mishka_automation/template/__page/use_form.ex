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

  The last field, Site, is a master's alone (`restricted`): a combobox that searches the active
  sites a page at a time (`MishkaAutomationWeb.Pickers.sites/2`), filled with the site the page
  works in. A master's workflow is made on the site picked there, by the master acting as that
  site's admin (`MishkaCmsCore.Accounts.AdminSite.acting/2`); a site admin's on the `site_id` of
  `defaults`, their own. With no site the form says so under the field and makes nothing.

  The page opens it with `template` (the key), `site_id`, `actor`, `name` and `answers` in its
  `defaults`. Each change of the questions is handed to the page as the setup's are
  (`AnswersForm.changed/2`), so "Set up step by step" keeps what was typed, and a pick of the site
  as `{:site_picked, UseForm, site_id}` (`changed/2`).
  """
  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Page.AnswersForm
  alias MishkaAutomationWeb.Pickers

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

        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          required true
          restricted true
          display_field :name
          search_field :name
          mode :search
          load &MishkaAutomationWeb.Pickers.sites/2

          ui do
            label fn -> dgettext("mishka_gervaz", "Site") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the sites by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No site matches") end

            description fn ->
              dgettext("mishka_gervaz", "The workflow is made on this site.")
            end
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
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :use do
      description "Makes a draft at level 1 from a template, named as given, with no sandbox try."
      accept [:template, :site_id, :name, :answers]

      validate present(:site_id),
        message: dgettext_noop("mishka_gervaz", "Pick the site to make it on.")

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
    The create of the use form: the workflow made from the template
    (`MishkaAutomation.create_from_template/3`), its id in `workflow_id` and its name as kept; its
    refusal as it is.
    """
    use Ash.Resource.ManualCreate

    alias Ash.Changeset
    alias MishkaCmsCore.Accounts.AdminSite

    @impl true
    def create(changeset, _opts, context) do
      site_id = Changeset.get_attribute(changeset, :site_id)

      params = %{
        name: Changeset.get_attribute(changeset, :name),
        answers: Changeset.get_attribute(changeset, :answers) || %{},
        try: false
      }

      case MishkaAutomation.create_from_template(
             Changeset.get_attribute(changeset, :template),
             params,
             actor: acting(context.actor, site_id),
             tenant: site_id
           ) do
        {:ok, workflow} ->
          changeset
          |> Changeset.force_change_attributes(%{workflow_id: workflow.id, name: workflow.name})
          |> Changeset.apply_attributes()

        {:error, error} ->
          {:error, error}
      end
    end

    defp acting(actor, site_id) do
      case AdminSite.master?(actor) do
        true -> AdminSite.acting(actor, site_id)
        false -> actor
      end
    end
  end
end
