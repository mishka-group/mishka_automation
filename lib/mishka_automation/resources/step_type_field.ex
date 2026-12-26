# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeField do
  @moduledoc """
  The fields of one step type's settings form as a gervaz table: the Its form tab of One step type
  (#63) lists them all, its Overview the first few (the `:short` view). Each row is one key the
  builder's Setup draws, from `MishkaAutomation.StepType.Page.Fields.rows/2`: its label and its
  name in the settings, its kind, whether it is needed, the value it starts with, and its rule or
  help.

  It keeps nothing: its read (`Ash.DataLayer.Simple`) builds the rows from the step type's code in
  the LiveView's own process (gervaz's `read_in_process`), under the actor's site, so a field whose
  choices are the site's (the HTTP step's Connection) lists them as the builder does. The rows
  change only when a plugin is installed or updated, so the table has no realtime.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomationWeb.StepType.Parts

  mishka_gervaz do
    table do
      identity do
        name :step_type_fields
        route "/admin/dashboard/automation/library/steps"
        stream_name :step_type_fields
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

        column :label do
          static true
          requires [:id, :label, :name, :required]
          label fn -> dgettext("mishka_gervaz", "Field") end
          render &Parts.field_cell/1
        end

        column :kind do
          static true
          requires [:kind]
          label fn -> dgettext("mishka_gervaz", "Kind") end
          render &Parts.kind_cell/1
        end

        column :required do
          static true
          requires [:required]
          label fn -> dgettext("mishka_gervaz", "Needed") end
          render &Parts.needed_cell/1
        end

        column :default do
          static true
          requires [:default]
          label fn -> dgettext("mishka_gervaz", "Starts as") end
          render &Parts.default_cell/1
        end

        column :rule do
          static true
          requires [:rule]
          label fn -> dgettext("mishka_gervaz", "What it takes") end
          render &Parts.rule_cell/1
        end
      end

      view :short do
        columns do
          default_sort position: :asc

          column :label do
            static true
            requires [:id, :label, :name, :required]
            label fn -> dgettext("mishka_gervaz", "Field") end
            render &Parts.field_cell/1
          end

          column :kind do
            static true
            requires [:kind]
            label fn -> dgettext("mishka_gervaz", "Kind") end
            render &Parts.kind_cell/1
          end

          column :rule do
            static true
            requires [:rule]
            label fn -> dgettext("mishka_gervaz", "What it takes") end
            render &Parts.rule_cell/1
          end
        end
      end

      filters do
        filter :step_type, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :step_type, value)
          end
        end

        filter :first, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :first, value)
          end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 100

        ui do
          show_total false
        end
      end

      empty_state message:
                    dgettext_noop("mishka_gervaz", "A step of this type has nothing to set up."),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "Its form could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The fields of one step type's settings form, in the order the builder draws them."
      primary? true
      argument :step_type, :string
      argument :first, :integer

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 100

      prepare fn query, context ->
        rows =
          __MODULE__.rows(
            Ash.Query.get_argument(query, :step_type),
            Ash.Query.get_argument(query, :first),
            context.actor,
            query.tenant
          )

        Ash.DataLayer.Simple.set_data(query, rows)
      end
    end
  end

  multitenancy do
    strategy :context
    global? true
  end

  attributes do
    attribute :id, :string do
      primary_key? true
      allow_nil? false
      public? true
    end

    attribute :position, :integer, public?: true
    attribute :name, :string, public?: true
    attribute :label, :string, public?: true
    attribute :kind, :string, public?: true
    attribute :required, :boolean, public?: true, default: false
    attribute :default, :string, public?: true
    attribute :rule, :string, public?: true
  end

  @doc """
  The fields of the step type `key` for `actor` on `site_id` (the actor's own site when it has
  one), the first `first` of them when given; none for a key no plugin registers.
  """
  @spec rows(String.t() | nil, integer() | nil, map() | nil, String.t() | nil) :: [struct()]
  def rows(nil, _first, _actor, _site_id), do: []

  def rows(key, first, actor, site_id) do
    case Plugins.fetch(:step_types, key) do
      {:ok, module} ->
        module
        |> Fields.rows(%{site_id: (actor && actor.site_id) || site_id, actor: actor})
        |> Enum.with_index()
        |> Enum.map(&row(key, &1))
        |> first(first)

      :error ->
        []
    end
  end

  defp row(key, {field, position}) do
    struct(__MODULE__,
      id: "#{key}-#{field.name}",
      position: position,
      name: to_string(field.name),
      label: field.label,
      kind: field.kind,
      required: field.required,
      default: field.default,
      rule: field.rule
    )
  end

  defp first(rows, n) when is_integer(n) and n > 0, do: Enum.take(rows, n)
  defp first(rows, _all), do: rows
end
