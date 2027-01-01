# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeWorkflow do
  @moduledoc """
  The Used by tab of One step type (#63) as a gervaz table: the site's workflows that hold a step
  of the type, newest change first, each opening One workflow, with its trigger, project, level and
  state, or "Cannot publish" for a step type no plugin registers.

  It is its own resource because a resource has one gervaz table, and `MishkaAutomation.Workflow`'s
  is the Workflows list: its lanes, Board, bulk actions and numbered pages are not a card's list.
  It keeps nothing: its read (`Ash.DataLayer.Simple`) runs `Workflow :holding_step_type` for the page that
  is asked for, as the person (their own policies), with the trigger, the project's name and the shown
  state loaded in the same query, and hands the rows to the data layer in the LiveView's own process
  (gervaz's `read_in_process`). For a master on All sites it runs `:master_holding_step_type`: every site's
  workflows, each with its site's name, which the Site filter keeps to one site's.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false,
    fragments: [MishkaAutomation.Resources.Fragments.SiteFilter]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Hub.Numbers
  alias MishkaAutomation.{Plugins, Workflow}
  alias MishkaAutomationWeb.{Helpers, Routes}
  alias MishkaAutomationWeb.StepType.UsageCells

  @most 100

  mishka_gervaz do
    table do
      identity do
        name :step_type_workflows
        route "/admin/dashboard/automation/library/steps"
        stream_name :step_type_workflows
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

      columns do
        default_sort position: :asc

        column :name do
          static true
          requires [:id, :name, :trigger, :site_name]
          label fn -> dgettext("mishka_gervaz", "Workflow") end
          render &UsageCells.workflow_cell/1

          ui do
            width "minmax(200px,2fr)"
          end
        end

        column :project_name do
          static true
          requires [:project_name]
          label fn -> dgettext("mishka_gervaz", "Project") end
          render &UsageCells.project_cell/1
        end

        column :level do
          static true
          requires [:level]
          label fn -> dgettext("mishka_gervaz", "Level") end
          render &UsageCells.level_cell/1
        end

        column :state do
          static true
          requires [:state, :missing]
          label fn -> dgettext("mishka_gervaz", "State") end
          render &UsageCells.workflow_state_cell/1
        end
      end

      filters do
        filter :step_type, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :step_type, value)
          end
        end
      end

      row do
        path fn record -> Routes.workflow_path(record.id) end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 100

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No workflow uses it."),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "Its workflows could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      url_sync do
        enabled false
      end

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The workflows that hold one step type, newest change first."
      primary? true
      argument :step_type, :string
      argument :site, :uuid

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: @most

      prepare build(sort: [:position])

      prepare fn query, context ->
        Ash.Query.before_action(query, &__MODULE__.read_page(&1, context.actor))
      end
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :uuid do
      primary_key? true
      allow_nil? false
      public? true
    end

    attribute :site_id, :uuid, public?: true

    attribute :site_name, :string,
      public?: true,
      description: "Whose it is, where every site's are read."

    attribute :position, :integer, public?: true
    attribute :name, :string, public?: true
    attribute :level, :integer, public?: true
    attribute :state, :atom, public?: true
    attribute :trigger, :term, public?: true
    attribute :project_name, :string, public?: true
    attribute :missing, :boolean, public?: true, default: false
  end

  @doc """
  Reads the rows of the page `query` asks for as `actor`: the site's the query is of, or with none every
  site's for a master, kept to one by its `:site`. No key, or no site for anyone else, reads none.
  """
  @spec read_page(Ash.Query.t(), map() | nil) :: Ash.Query.t()
  def read_page(query, actor) do
    %{step_type: key, site: site_id} = Map.merge(%{step_type: nil, site: nil}, query.arguments)

    Reads.page_rows(query, @most, fn offset, limit ->
      key
      |> holding(Numbers.scope(actor, query.tenant), actor)
      |> of_site(site_id)
      |> rows(key, offset, limit)
    end)
  end

  defp holding(key, scope, _actor) when is_nil(key) or is_nil(scope), do: nil

  defp holding(key, site_id, actor) when is_binary(site_id),
    do:
      Ash.Query.for_read(Workflow, :holding_step_type, %{key: key}, actor: actor, tenant: site_id)

  defp holding(key, master, _actor) do
    Workflow
    |> Ash.Query.for_read(:master_holding_step_type, %{key: key}, actor: master)
    |> Ash.Query.load(site: [:name])
  end

  defp of_site(query, site_id) when is_nil(query) or is_nil(site_id), do: query
  defp of_site(query, site_id), do: Ash.Query.filter(query, site_id == ^site_id)

  defp rows(nil, _key, _offset, _limit), do: []

  defp rows(query, key, offset, limit) do
    missing? = Plugins.fetch(:step_types, key) == :error

    query
    |> Ash.Query.load([:shown_state, :trigger, :project_name])
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(page: [offset: offset, limit: limit])
    |> Map.fetch!(:results)
    |> Enum.with_index()
    |> Enum.map(&row(&1, missing?))
  end

  defp row({workflow, position}, missing?) do
    struct(__MODULE__,
      id: workflow.id,
      site_id: workflow.site_id,
      site_name: Helpers.site_name(workflow),
      position: position,
      name: workflow.name,
      level: workflow.level,
      state: workflow.shown_state,
      trigger: workflow.trigger,
      project_name: workflow.project_name,
      missing: missing?
    )
  end
end
