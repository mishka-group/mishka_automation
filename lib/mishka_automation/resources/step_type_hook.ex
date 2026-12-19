# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypeHook do
  @moduledoc """
  "Hooks on this step type" of One step type's Hooks tab (#63) as a gervaz table: every act around
  a step of the type, in the order it runs (`MishkaAutomationWeb.StepType.Tabs.Hooks.places/1`):
  the engine's own acts, then the plugins mishka_installer holds on each step event by priority,
  with the step type itself as the step. A row opens the page's hook drawer (`"open_hook"` with its
  `place` and `index`).

  It keeps nothing: its read (`Ash.DataLayer.Simple`) reads the engine's list and mishka_installer's
  registry in the LiveView's own process (gervaz's `read_in_process`). The list changes only when a
  plugin is installed, turned on or off, or given another priority.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepType.Page.Record
  alias MishkaAutomationWeb.StepType.Parts
  alias MishkaAutomationWeb.StepType.Tabs.Hooks

  mishka_gervaz do
    table do
      identity do
        name :step_type_hooks
        route "/admin/dashboard/automation/library/steps"
        stream_name :step_type_hooks
      end

      source do
        read_in_process true

        actions do
          read :read
          get :read
          destroy :read
        end
      end

      row do
        event "open_hook"
        payload fn record -> %{place: record.place, index: record.index} end
      end

      columns do
        default_sort position: :asc

        column :label do
          static true
          requires [:id, :label, :from]
          label fn -> dgettext("mishka_gervaz", "Plugin and hook") end
          render &Parts.hook_cell/1
        end

        column :runs do
          static true
          requires [:runs, :order]
          label fn -> dgettext("mishka_gervaz", "Runs") end
          render &Parts.hook_runs_cell/1
        end

        column :can do
          static true
          requires [:can]
          label fn -> dgettext("mishka_gervaz", "What it can do") end
          render &Parts.hook_can_cell/1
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

      pagination do
        type :load_more
        page_size 20
        max_page_size 100

        ui do
          show_total false
        end
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No hook acts around this step type."),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "Its hooks could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "Every act around a step of one type, in the order it runs."
      primary? true
      argument :step_type, :string

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 100

      prepare fn query, context ->
        rows =
          __MODULE__.rows(Ash.Query.get_argument(query, :step_type), context.actor, query.tenant)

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
    attribute :place, :string, public?: true
    attribute :index, :integer, public?: true
    attribute :label, :string, public?: true
    attribute :from, :string, public?: true
    attribute :runs, :string, public?: true
    attribute :order, :string, public?: true
    attribute :can, :string, public?: true
  end

  @doc "Every act around a step of the type `key`, in the order it runs; none for no key."
  @spec rows(String.t() | nil, map() | nil, String.t() | nil) :: [struct()]
  def rows(nil, _actor, _site_id), do: []

  def rows(key, actor, site_id) do
    places = key |> Record.of((actor && actor.site_id) || site_id, actor) |> Hooks.places()

    places
    |> Enum.flat_map(fn place ->
      place.hooks |> Enum.with_index() |> Enum.map(&{place, &1})
    end)
    |> Enum.with_index()
    |> Enum.map(fn {{place, {_hook, index}}, position} ->
      said = Hooks.hook(places, place.key, index)

      struct(__MODULE__,
        id: "#{place.key}-#{index}",
        position: position,
        place: place.key,
        index: index,
        label: said.title,
        from: said.from,
        runs: place.runs,
        order: said.order,
        can: said.can
      )
    end)
  end
end
