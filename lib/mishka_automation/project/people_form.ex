# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Project.PeopleForm do
  @moduledoc """
  "Add people" of a project's People (the Projects page's drawer) as mishka_gervaz declares it:
  many people of the project's site at once, picked in a searchable combobox that offers only
  those who hold no role in it yet (`MishkaAutomationWeb.Pickers.newcomers/2`), and the role they
  start with. Each one's role can be changed on its own afterwards (`MishkaAutomation.ProjectMember`'s
  `:change_role`, its own gervaz form), so every person ends up with the role that fits them.

  It holds nothing of its own: `:add` (a site's) and `:master_add` (a master's, with the project's
  site in `site_id`) give each person picked a role through `MishkaAutomation.ProjectMember`'s own
  `:add` and `:master_add`, as the person on the page, in one transaction, so the member's own
  policies and checks decide and one refusal adds nobody.

  The panel opens it with `defaults`: `project_id`, `site_id` (the project's site, which a
  master's Site field shows and cannot change) and `role`.
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @roles [:viewer, :runner, :editor, :publisher]

  mishka_gervaz do
    form do
      identity do
        name :project_people
      end

      source do
        actions do
          create {:master_add, :add}
          read :read
        end

        access :update, false
      end

      groups do
        group :who do
          fields [:site_id, :project_id, :user_ids, :role]
        end
      end

      fields do
        field :site_id, :relation do
          resource MishkaCmsCore.Runtime.Site
          restricted true
          show_on :create
          readonly &SiteField.handed?/1
          display_field :name
          search_field :name
          mode :search

          ui do
            label &SiteField.label/0
          end
        end

        field :project_id, :hidden

        field :user_ids, :relation do
          required true
          resource MishkaCmsCore.Accounts.User
          display_field &MishkaAutomationWeb.Pickers.person_label/2
          search_field :email
          mode :search_multi
          load_action :read
          load &Pickers.newcomers/2

          ui do
            label fn -> dgettext("mishka_gervaz", "People") end
            placeholder fn -> dgettext("mishka_gervaz", "Search people of this site by email") end

            empty_text fn ->
              dgettext("mishka_gervaz", "Nobody of this site without a role in it matches")
            end
          end
        end

        field :role, :choice_cards do
          required true
          default "runner"
          options &__MODULE__.role_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Their role in this project") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Each person's role can be changed on its own afterwards."
              )
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Add them") end
          loading_label fn -> dgettext("mishka_gervaz", "Adding…") end
        end
      end

      data_loader do
        relation MishkaAutomationWeb.PersonSearch
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    create :add do
      description "Gives the people picked a role in a project of the person's own site."
      accept [:project_id, :user_ids, :role]
      validate {TenantContext, require_master: false}

      validate present(:user_ids),
        message: dgettext_noop("mishka_gervaz", "Pick at least one person.")

      manual __MODULE__.Add
    end

    create :master_add do
      description "Gives the people picked a role in a project of the site `site_id`: a master."
      accept [:site_id, :project_id, :user_ids, :role]
      validate present(:site_id)
      validate {TenantContext, require_master: true}

      validate present(:user_ids),
        message: dgettext_noop("mishka_gervaz", "Pick at least one person.")

      manual __MODULE__.Add
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :project_id, :uuid, public?: true, allow_nil?: false
    attribute :user_ids, {:array, :uuid}, public?: true, default: []

    attribute :role, :atom do
      public? true
      allow_nil? false
      default :runner
      constraints one_of: @roles
    end

    attribute :added, :integer, public?: true, default: 0
  end

  @doc "The four roles, each with what it allows, lowest first, as choice cards."
  @spec role_options() :: [keyword()]
  def role_options do
    [
      [
        value: "viewer",
        label: dgettext("mishka_gervaz", "Viewer"),
        description: dgettext("mishka_gervaz", "Sees its workflows and runs.")
      ],
      [
        value: "runner",
        label: dgettext("mishka_gervaz", "Runner"),
        description: dgettext("mishka_gervaz", "Also starts a run and answers its cards.")
      ],
      [
        value: "editor",
        label: dgettext("mishka_gervaz", "Editor"),
        description: dgettext("mishka_gervaz", "Also builds and changes drafts.")
      ],
      [
        value: "publisher",
        label: dgettext("mishka_gervaz", "Publisher"),
        description: dgettext("mishka_gervaz", "Also publishes, and manages its people.")
      ]
    ]
  end

  defmodule Add do
    @moduledoc """
    Gives every person picked the role through `MishkaAutomation.ProjectMember`'s own action, in
    one transaction, all of them or none: `:master_add` on the site picked for a master's
    `:master_add`, `:add` on the person's own site for `:add`.
    """
    use Ash.Resource.ManualCreate

    alias Ash.Changeset

    @impl true
    def create(changeset, _opts, context) do
      attributes =
        Map.new(
          [:site_id, :project_id, :user_ids, :role],
          &{&1, Changeset.get_attribute(changeset, &1)}
        )

      with {:ok, added} <- add(changeset.action.name, attributes, changeset.tenant, context.actor) do
        {:ok,
         struct(
           changeset.resource,
           Map.merge(attributes, %{id: Ash.UUID.generate(), added: added})
         )}
      end
    end

    defp add(:master_add, attributes, _tenant, actor),
      do: bulk(attributes, [site_id: attributes.site_id], :master_add, actor: actor)

    defp add(:add, attributes, tenant, actor),
      do: bulk(attributes, [], :add, actor: actor, tenant: tenant)

    defp bulk(attributes, extra, action, opts) do
      inputs =
        Enum.map(
          attributes.user_ids,
          &Map.new(
            [project_id: attributes.project_id, user_id: &1, role: attributes.role] ++ extra
          )
        )

      result =
        Ash.bulk_create(
          inputs,
          MishkaAutomation.ProjectMember,
          action,
          [
            transaction: :all,
            rollback_on_error?: true,
            return_errors?: true,
            stop_on_error?: true
          ] ++ opts
        )

      case result do
        %Ash.BulkResult{status: :success} -> {:ok, length(inputs)}
        %Ash.BulkResult{errors: [error | _rest]} -> {:error, error}
        %Ash.BulkResult{} -> {:error, "The people could not be added."}
      end
    end
  end
end
