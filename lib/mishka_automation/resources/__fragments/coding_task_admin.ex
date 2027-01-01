# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.CodingTaskAdmin do
  @moduledoc """
  The table "Tasks it took" of a machine's page (#71), half of `MishkaAutomation.CodingTask`.

  The page fixes the filter `machine` to one machine: the tasks its agent has or had last and, for the
  server runner, the ones it checked, the last touched first. `kind` keeps the factory's tasks
  (`factory`), the ones a workflow's step made (`step`) or the tries of a case on Evals (`eval`).

  Live: a task that changes is read again (`MishkaAutomation.Topics.coding/1`).
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaCmsCore.Runtime.Resources.Validations.TenantContext

  actions do
    read :on_machine do
      description "The tasks of one site a machine took or checked, the last touched first, a page at a time."
      argument :machine_id, :uuid

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      filter expr(is_nil(^arg(:machine_id)) or on_machine?(machine_id: ^arg(:machine_id)))
      prepare build(sort: [last_call_at: :desc_nils_last, id: :desc])
    end

    read :master_on_machine do
      description "The same for a machine of any site: a master on All sites."
      multitenancy :bypass_all
      argument :machine_id, :uuid
      validate {TenantContext, require_master: true}

      pagination offset?: true,
                 keyset?: true,
                 countable: true,
                 default_limit: 20,
                 required?: false

      filter expr(is_nil(^arg(:machine_id)) or on_machine?(machine_id: ^arg(:machine_id)))
      prepare build(sort: [last_call_at: :desc_nils_last, id: :desc])
    end
  end

  calculations do
    calculate :on_machine?,
              :boolean,
              expr(
                machine_id == ^arg(:machine_id) or
                  exists(
                    MishkaAutomation.CodingSubmit,
                    task_id == parent(id) and checker_id == ^arg(:machine_id)
                  )
              ) do
      argument :machine_id, :uuid
      description "Whether the machine has it, had it last, or checked what was handed in."
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :coding_machine_tasks
        route "/admin/dashboard/automation/agents"
        stream_name :coding_machine_tasks
      end

      source do
        actions do
          read {:master_on_machine, :on_machine}
          get {:master_get, :read}
        end
      end

      columns do
        column :title do
          static true

          requires [
            :id,
            :site_id,
            :kind,
            :title,
            :repository,
            :number,
            :source,
            :state,
            :run_stopped?,
            :stage,
            :fix_round,
            :last_call_at,
            :inserted_at
          ]

          label fn -> dgettext("mishka_gervaz", "Task") end
        end
      end

      filters do
        filter :machine, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :machine_id, value)
          end
        end

        filter :kind, :text do
          visible false

          apply fn
            query, "factory", _assigns -> Ash.Query.filter(query, kind == :factory)
            query, "step", _assigns -> Ash.Query.filter(query, kind == :step)
            query, "eval", _assigns -> Ash.Query.filter(query, kind == :eval)
            query, _all, _assigns -> query
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation"
        events ["agents"]
        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 60
      end

      url_sync do
        enabled false
      end

      empty_state message: dgettext_noop("mishka_gervaz", "It took no task yet"), icon: "git"

      error_state message: dgettext_noop("mishka_gervaz", "The tasks could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.CodingMachineTasks
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end
end
