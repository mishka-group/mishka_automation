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
  It keeps nothing: its read (`Ash.DataLayer.Simple`) runs `Workflow :holding_step_type` once, as
  the person (their own policies) on the site they read, with the trigger, the project's name and
  the shown state loaded in the same query, and hands the rows to the data layer, which pages them
  (`:load_more`) in the LiveView's own process (gervaz's `read_in_process`). A site of nil (a master
  on All sites) is never mounted: the tab asks for a site first.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, Workflow}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.StepType.UsageCells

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
          requires [:id, :name, :trigger]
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
      description "The workflows of the site that hold one step type, newest change first."
      primary? true
      argument :step_type, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 100

      prepare fn query, context ->
        key = Ash.Query.get_argument(query, :step_type)

        case __MODULE__.rows(key, context.actor, query.tenant) do
          {:ok, rows} -> Ash.DataLayer.Simple.set_data(query, rows)
          {:error, error} -> Ash.Query.add_error(query, error)
        end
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

    attribute :position, :integer, public?: true
    attribute :name, :string, public?: true
    attribute :level, :integer, public?: true
    attribute :state, :atom, public?: true
    attribute :trigger, :term, public?: true
    attribute :project_name, :string, public?: true
    attribute :missing, :boolean, public?: true, default: false
  end

  @doc """
  Every workflow of `site_id` that holds the step type `key`, `actor` allowing, newest change
  first, as rows. No key or no site reads none. One query.
  """
  @spec rows(String.t() | nil, map() | nil, String.t() | nil) ::
          {:ok, [struct()]} | {:error, term()}
  def rows(nil, _actor, _site_id), do: {:ok, []}
  def rows(_key, _actor, nil), do: {:ok, []}

  def rows(key, actor, site_id) do
    missing? = Plugins.fetch(:step_types, key) == :error

    Workflow
    |> Ash.Query.for_read(:holding_step_type, %{key: key}, actor: actor, tenant: site_id)
    |> Ash.Query.load([:shown_state, :trigger, :project_name])
    |> Ash.read(actor: actor, tenant: site_id)
    |> case do
      {:ok, workflows} ->
        {:ok, workflows |> Enum.with_index() |> Enum.map(&row(&1, missing?))}

      {:error, error} ->
        {:error, error}
    end
  end

  defp row({workflow, position}, missing?) do
    struct(__MODULE__,
      id: workflow.id,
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
