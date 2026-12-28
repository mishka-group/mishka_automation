# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.People.AccessForm do
  @moduledoc """
  "Give a person access" on People (#32) and "Add a role" and "Role of X in Y" on one person (#62)
  as mishka_gervaz declares them: a person of the site, a project, their role in it, whether
  the project's decision cards reach them ("May answer decision cards of this project",
  `MishkaAutomation.ProjectMember`'s `may_answer`) and, for a publisher, how far they may raise a
  workflow of the project ("May raise a workflow up to", `raise_to`). Only the site's owner and the
  masters see that last field (`MishkaAutomation.Workflow.Trust.raiser?/1`); for anyone else the
  ceiling is kept as it is.

  People asks for the person's **Budget a month** too (`offers_budget?/1`), of whoever may set one: the
  site's owner and the masters. It is the person's own month budget (`MishkaAutomation.Budget`), the
  one "Change the budget" of their page opens; 0 means that they cannot start a run that costs.

  It holds nothing of its own. Saving writes one role for one project through
  `MishkaAutomation.ProjectMember`'s own actions, as the person on the page, so the member's
  policies decide (`Save`): `:add` (`:master_add`) when the person holds no role in that project,
  `:change_role` (`:master_change_role`) when they do, since a new role for the same project
  replaces the old one. A person removed from Automation (`MishkaAutomation.Removal`) gets no role
  until their roles are given back. "May answer" is asked only for a role that holds `answer` on
  the site (`offers_answer?/1`; a Viewer, as the roles ship, does not) and is saved off for any
  other. A person given a role who holds no permission that opens Automation also gets the one
  that does (`MishkaAutomation.People.CmsAccess.open/2`), when the person on the page may grant it;
  otherwise the role is saved and People says they cannot open Automation yet. The record it
  answers says what changed (`member_id`, `created?`, `was_role`, `was_may_answer`,
  `was_raise_to`, `opened_permission_id`), so the page can take it back (Undo).

  The page opens it with `defaults`: `site_id`, and for one person `user_id` (the Person field is
  then not shown), and for a role's Edit `project_id`, `role`, `may_answer` and `raise_to` (`"0"`:
  cannot raise).
  """

  use Ash.Resource, domain: MishkaAutomation, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomation.People.{CmsAccess, Monthly}
  alias MishkaAutomation.Settings.{Installed, Roles}
  alias MishkaAutomation.Workflow.Trust
  alias MishkaAutomationWeb.{FormState, Pickers}
  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  @roles [:viewer, :runner, :editor, :publisher]

  mishka_gervaz do
    form do
      identity do
        name :people_access
      end

      source do
        actions do
          create {:master_save, :save}
          read :read
        end

        access :update, false
      end

      groups do
        group :who do
          fields [:site_id, :user_id, :project_id, :role, :may_answer, :raise_to, :budget]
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

        field :user_id, :relation do
          required true
          resource MishkaCmsCore.Accounts.User
          display_field &Pickers.person_label/2
          search_field :email
          mode :search
          load_action :read
          depends_on :site_id
          load &Pickers.outsiders/2
          visible &__MODULE__.picks_person?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Person") end

            placeholder fn ->
              dgettext("mishka_gervaz", "Search the users of this site by email")
            end

            empty_text fn ->
              dgettext(
                "mishka_gervaz",
                "Every user of this site has a role in Automation already."
              )
            end

            no_match_text fn ->
              dgettext("mishka_gervaz", "No user of this site without a role matches.")
            end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Only users of this site who have no role in Automation yet."
              )
            end
          end
        end

        field :project_id, :relation do
          required true
          resource MishkaAutomation.Project
          display_field &Pickers.project_label/2
          search_field :name
          mode :search
          load_action :pick
          depends_on :site_id
          load &Pickers.managed_projects/2
          readonly fn state -> Map.get(state.defaults || %{}, :fixed_project) == true end

          ui do
            label fn -> dgettext("mishka_gervaz", "Project") end
            placeholder fn -> dgettext("mishka_gervaz", "Search the projects by name") end
            empty_text fn -> dgettext("mishka_gervaz", "No project you manage matches") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "One role for a project. A new role for the same project replaces the old one."
              )
            end
          end
        end

        field :role, :choice_cards do
          required true
          default "runner"
          options &__MODULE__.role_options/0

          ui do
            label fn -> dgettext("mishka_gervaz", "Role in that project") end
          end
        end

        field :may_answer, :toggle do
          visible &__MODULE__.offers_answer?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "May answer decision cards of this project") end

            note fn ->
              dgettext(
                "mishka_gervaz",
                "Off: cards of this project are never sent to them."
              )
            end
          end
        end

        field :raise_to, :select do
          default "0"
          options &__MODULE__.ceiling_options/0
          visible &__MODULE__.offers_ceiling?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "May raise a workflow up to") end
          end
        end

        field :budget, :number do
          required true
          visible &__MODULE__.offers_budget?/1

          ui do
            label fn -> dgettext("mishka_gervaz", "Budget a month") end
            suffix "USD"

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Runs they start and steps of their own agent count here. 0 means they cannot start a run that costs."
              )
            end
          end
        end
      end

      submit do
        create do
          label fn -> dgettext("mishka_gervaz", "Save the role") end
          loading_label fn -> dgettext("mishka_gervaz", "Saving…") end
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

    create :save do
      description "Gives a person of the person's own site one role in one project, or changes it."
      accept [:user_id, :project_id, :role, :may_answer, :raise_to, :budget]
      validate {TenantContext, require_master: false}
      validate {__MODULE__.BudgetAsked, []}
      manual __MODULE__.Save
    end

    create :master_save do
      description "Gives a person of the site `site_id` one role in one project, or changes it: a master."
      accept [:site_id, :user_id, :project_id, :role, :may_answer, :raise_to, :budget]
      validate present(:site_id)
      validate {TenantContext, require_master: true}
      validate {__MODULE__.BudgetAsked, []}
      manual __MODULE__.Save
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :site_id, :uuid, public?: true
    attribute :user_id, :uuid, public?: true, allow_nil?: false
    attribute :project_id, :uuid, public?: true, allow_nil?: false

    attribute :role, :atom do
      public? true
      allow_nil? false
      default :runner
      constraints one_of: @roles
    end

    attribute :may_answer, :boolean, public?: true, allow_nil?: false, default: false

    attribute :raise_to, :integer do
      public? true
      constraints min: 0, max: 4
      description "How far a publisher may raise a workflow: 0 cannot; nil keeps what they have."
    end

    attribute :budget, :decimal do
      public? true
      description "The person's month budget, in US dollars; nil keeps what they have."
    end

    attribute :member_id, :uuid, public?: true
    attribute :created?, :boolean, public?: true, default: true
    attribute :was_role, :atom, public?: true
    attribute :was_may_answer, :boolean, public?: true
    attribute :was_raise_to, :integer, public?: true
    attribute :opened_permission_id, :uuid, public?: true
    attribute :budget_id, :uuid, public?: true
    attribute :was_cap, :decimal, public?: true
  end

  @doc """
  Whether the form asks "May answer decision cards of this project": for a role that holds
  `answer` on the form's site (`MishkaAutomation.Settings.Roles`).
  """
  @spec offers_answer?(map()) :: boolean()
  def offers_answer?(state) do
    role = FormState.value(state, :role, "runner")
    site_id = Map.get(state.defaults || %{}, :site_id) || site(Map.get(state, :current_user))

    role in Enum.map(Roles.holding("answer", site_id), &to_string/1)
  end

  defp site(%{site_id: site_id}), do: site_id
  defp site(_nobody), do: nil

  @doc "Whether the form asks for the person: not when the page gave one (`defaults`, `user_id`)."
  @spec picks_person?(map()) :: boolean()
  def picks_person?(state), do: is_nil(Map.get(state.defaults || %{}, :user_id))

  @doc """
  Whether the form asks how far the person may raise a workflow: for a publisher, and only when
  the person on the page is the site's owner or a master.
  """
  @spec offers_ceiling?(map()) :: boolean()
  def offers_ceiling?(state) do
    FormState.value(state, :role, "runner") == "publisher" and
      Trust.raiser?(Map.get(state, :current_user))
  end

  @doc """
  Whether the form asks for the person's month budget: where it picks the person, for the site's owner
  or a master, on a site that holds budgets.
  """
  @spec offers_budget?(map()) :: boolean()
  def offers_budget?(state) do
    site_id = Map.get(state.defaults || %{}, :site_id) || FormState.value(state, :site_id, nil)
    picks_person?(state) and sets_budget?(Map.get(state, :current_user), site_id)
  end

  @doc "Whether `person` may set a person's month budget on `site_id` (nil: none picked yet)."
  @spec sets_budget?(map() | nil, String.t() | nil) :: boolean()
  def sets_budget?(person, site_id),
    do: Trust.raiser?(person) and (is_nil(site_id) or Installed.budget_on?(site_id))

  @doc "How far a publisher may raise a workflow, as the design offers it."
  @spec ceiling_options() :: [{String.t(), String.t()}]
  def ceiling_options do
    [
      {dgettext("mishka_gervaz", "Cannot raise a level"), "0"},
      {dgettext("mishka_gervaz", "Level 2"), "2"},
      {dgettext("mishka_gervaz", "Level 3"), "3"},
      {dgettext("mishka_gervaz", "Level 4"), "4"}
    ]
  end

  @doc "The four roles, each with what it allows, lowest first, as choice cards."
  @spec role_options() :: [keyword()]
  def role_options do
    for role <- MishkaAutomationWeb.People.Page.roles() do
      [value: to_string(role.key), label: role.name, description: role.text]
    end
  end

  @doc """
  Takes back what a save (`saved`, the record the form answered) did, as `actor`, through the
  member's own actions so its policies decide: a role given anew is taken away (`:remove`), a
  role changed gets its old role, its old "May answer" and its old ceiling back (`:change_role`).
  The permission the save gave to open Automation (`opened_permission_id`) is taken back too, and the
  budget it set or changed (`budget_id`, `was_cap`).
  """
  @spec undo(struct(), map()) :: :ok | {:error, term()}
  def undo(%__MODULE__{budget_id: id} = saved, actor) when is_binary(id) do
    with :ok <- undo(%{saved | budget_id: nil}, actor),
         do: Monthly.back(id, saved.was_cap, site_id(saved, actor), actor)
  end

  def undo(%__MODULE__{opened_permission_id: opened} = saved, actor) when is_binary(opened) do
    with :ok <- undo(%{saved | opened_permission_id: nil}, actor),
         do: CmsAccess.close(saved.user_id, opened, actor)
  end

  def undo(%__MODULE__{member_id: id} = saved, actor) do
    case Ash.get(MishkaAutomation.ProjectMember, id,
           tenant: site_id(saved, actor),
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} ->
        {:error, :gone}

      {:ok, member} when saved.created? ->
        MishkaAutomation.Scope.destroy(member, :remove, actor)

      {:ok, member} ->
        params = %{
          role: saved.was_role,
          may_answer: saved.was_may_answer,
          raise_to: saved.was_raise_to
        }

        with {:ok, _member} <- MishkaAutomation.Scope.update(member, :change_role, params, actor),
             do: :ok

      {:error, error} ->
        {:error, error}
    end
  end

  defp site_id(saved, actor), do: saved.site_id || (actor && actor.site_id)

  defmodule BudgetAsked do
    @moduledoc "Holds a month budget the form asked for to 0 to 250 US dollars, and refuses an empty one. One that is no number is refused by its type alone."
    use Ash.Resource.Validation
    use Gettext, backend: MishkaCmsCore.Gettext

    @impl true
    def validate(changeset, _opts, _context) do
      asked? = Enum.any?([:budget, "budget"], &is_map_key(changeset.params, &1))
      typed? = :budget in changeset.invalid_keys

      case Ash.Changeset.get_attribute(changeset, :budget) do
        nil when typed? -> :ok
        nil when asked? -> refuse(dgettext("mishka_gervaz", "This is needed."))
        nil -> :ok
        budget -> held(Decimal.compare(budget, 0), Decimal.compare(budget, 250))
      end
    end

    defp held(:lt, _most), do: refuse(dgettext("mishka_gervaz", "At least 0 USD."))
    defp held(_least, :gt), do: refuse(dgettext("mishka_gervaz", "At most 250 USD."))
    defp held(_least, _most), do: :ok

    defp refuse(message), do: {:error, field: :budget, message: message}
  end

  defmodule Save do
    @moduledoc """
    Writes the one role: `:add` (`:master_add`) when the person holds none in the project,
    `:change_role` (`:master_change_role`) when they do, as the person on the page. A person whose
    removal is open gets nothing. A ceiling the form did not ask (`raise_to` nil) is kept, `0`
    takes it away. The form never offers the ceiling to someone who may not raise a level, so a
    `0` from them is only the field's default and keeps the ceiling too. The month budget it asked for is
    written with the role: both or none.
    """
    use Ash.Resource.ManualCreate
    use Gettext, backend: MishkaCmsCore.Gettext

    require Ash.Query

    alias Ash.Changeset
    alias MishkaAutomation.{Budget, ProjectMember, Removal, Scope}
    alias MishkaAutomation.People.{AccessForm, CmsAccess, Monthly}
    alias MishkaAutomation.Settings.Roles
    alias MishkaAutomation.Workflow.Trust

    @impl true
    def create(changeset, _opts, context) do
      values =
        Map.new(
          [:site_id, :user_id, :project_id, :role, :may_answer, :raise_to, :budget],
          &{&1, Changeset.get_attribute(changeset, &1)}
        )

      site_id = values.site_id || changeset.tenant
      actor = context.actor

      with :ok <- not_removed(values.user_id, site_id),
           {:ok, result} <- both(values, site_id, actor) do
        {:ok,
         struct(changeset.resource, Map.merge(values, Map.put(result, :id, Ash.UUID.generate())))}
      end
    end

    defp not_removed(user_id, site_id) do
      Removal
      |> Ash.Query.filter(user_id == ^user_id and is_nil(given_back_at))
      |> Ash.exists?(tenant: site_id, authorize?: false)
      |> case do
        false ->
          :ok

        true ->
          {:error,
           Ash.Error.Changes.InvalidAttribute.exception(
             field: :user_id,
             message: gettext("This person has no role any more. Give the roles back first.")
           )}
      end
    end

    defp both(%{budget: nil} = values, site_id, actor), do: save(values, site_id, actor)

    defp both(values, site_id, actor) do
      case AccessForm.sets_budget?(actor, site_id) do
        true ->
          Ash.transact([ProjectMember, Budget], fn -> with_budget(values, site_id, actor) end)

        false ->
          save(values, site_id, actor)
      end
    end

    defp with_budget(%{budget: budget, user_id: user_id} = values, site_id, actor) do
      with {:ok, saved} <- save(values, site_id, actor),
           {:ok, set} <- Monthly.set(user_id, budget, site_id, actor),
           do: Map.merge(saved, set)
    end

    defp save(values, site_id, actor) do
      values = answering(values, site_id)
      user_id = values.user_id
      project_id = values.project_id

      ProjectMember
      |> Ash.Query.filter(user_id == ^user_id and project_id == ^project_id)
      |> Ash.read_one(tenant: site_id, authorize?: false)
      |> case do
        {:ok, nil} ->
          params =
            values
            |> Map.take([:project_id, :user_id, :role, :may_answer])
            |> ceiling(values, actor)

          with {:ok, member} <- Scope.create(ProjectMember, :add, params, actor, site_id),
               {:ok, opened} <- CmsAccess.open(user_id, actor) do
            {:ok, %{member_id: member.id, created?: true, opened_permission_id: opened}}
          end

        {:ok, member} ->
          params = values |> Map.take([:role, :may_answer]) |> ceiling(values, actor)

          with {:ok, _changed} <- Scope.update(member, :change_role, params, actor) do
            {:ok,
             %{
               member_id: member.id,
               created?: false,
               was_role: member.role,
               was_may_answer: member.may_answer,
               was_raise_to: member.raise_to
             }}
          end

        error ->
          error
      end
    end

    defp answering(%{role: role} = values, site_id) do
      case role in Roles.holding("answer", site_id) do
        true -> values
        false -> %{values | may_answer: false}
      end
    end

    defp ceiling(params, %{raise_to: nil}, _actor), do: params

    defp ceiling(params, %{raise_to: 0}, actor) do
      case Trust.raiser?(actor) do
        true -> Map.put(params, :raise_to, nil)
        false -> params
      end
    end

    defp ceiling(params, %{raise_to: to}, _actor), do: Map.put(params, :raise_to, to)
  end
end
