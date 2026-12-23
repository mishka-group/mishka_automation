# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.BulkRow do
  @moduledoc """
  One workflow of a bulk work (`MishkaAutomation.BulkWork`): `waiting` for its turn, `done` (with a
  `why` when an Undo brought it back paused though it was live), or
  `left` as it was with the sentence that says why (`why`), or `not_reached` when the work was
  stopped before it, until the work goes on (`:wait_again`). It keeps the workflow's name, so a
  workflow deleted since is still named.

  Only the engine writes it. The person who asked for the work reads it: the ones left out are the
  gervaz table of the page's "Left as they were" window, searched by name or reason and read a page
  at a time.
  """

  use Ash.Resource,
    otp_app: :mishka_automation,
    domain: MishkaAutomation,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [MishkaGervaz.Resource]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias AshOban.Checks.AshObanInteraction
  alias MishkaAutomation.Resources.Checks.OwnRow

  postgres do
    table "mishka_automation_bulk_rows"
    repo Application.compile_env!(:mishka_cms_core, :repo)

    references do
      reference :site, on_delete: :delete
      reference :work, on_delete: :delete
    end

    custom_indexes do
      index [:work_id, :state, :position], all_tenants?: true
      index [:site_id], all_tenants?: true
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :bulk_left
        route "/admin/dashboard/automation/workflows"
        stream_name :bulk_left
      end

      source do
        actions do
          read {:left_of, :left_of}
          get {:read, :read}
        end

        preload do
          master [:site]
        end
      end

      columns do
        column :name do
          static true
          requires [:id, :workflow_id, :name, :why, :position, :site_id]
          label fn -> dgettext("mishka_gervaz", "Workflow") end
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :q, value) end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
          end
        end

        filter :work, :text do
          visible false
          apply fn query, value, _assigns -> Ash.Query.set_argument(query, :work_id, value) end
        end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 100
      end

      empty_state message: dgettext_noop("mishka_gervaz", "None was left out"),
                  filtered_message: dgettext_noop("mishka_gervaz", "Nothing here matches"),
                  icon: "check"

      error_state message: dgettext_noop("mishka_gervaz", "The list could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.BulkLeftRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    defaults [:read]

    read :left_of do
      description "The workflows a bulk work left as they were or could not bring back live, in its order, found by name or reason: its person."
      multitenancy :bypass
      argument :work_id, :uuid, allow_nil?: false
      argument :q, :string, constraints: [max_length: 120]

      filter expr(
               work_id == ^arg(:work_id) and (state in [:left, :not_reached] or not is_nil(why))
             )

      filter expr(is_nil(^arg(:q)) or contains(name, ^arg(:q)) or contains(why, ^arg(:q)))

      prepare build(sort: [position: :asc])

      pagination offset?: true,
                 countable: true,
                 default_limit: 20,
                 max_page_size: 100,
                 required?: false
    end

    create :add do
      description "The engine keeps one workflow of a work."
      accept [:work_id, :site_id, :workflow_id, :name, :position]
    end

    update :mark do
      description "The engine says how a row ended, once."
      accept [:state, :why, :live_again]
      change filter(expr(state == :waiting))
    end

    update :wait_again do
      description "The engine: its work goes on, so it waits for its turn again."
      accept []
      change filter(expr(state == :not_reached))
      change set_attribute(:state, :waiting)
      change set_attribute(:why, nil)
    end
  end

  policies do
    bypass AshObanInteraction do
      authorize_if always()
    end

    policy action_type([:create, :update]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if {OwnRow, by: [work: :user_id]}
    end
  end

  multitenancy do
    strategy :attribute
    attribute :site_id
    global? true
  end

  attributes do
    uuid_v7_primary_key :id

    attribute :workflow_id, :uuid, allow_nil?: false, public?: true
    attribute :name, :ci_string, allow_nil?: false, public?: true
    attribute :position, :integer, allow_nil?: false, public?: true

    attribute :state, :atom do
      allow_nil? false
      public? true
      default :waiting
      constraints one_of: [:waiting, :done, :left, :not_reached]
    end

    attribute :why, :ci_string,
      public?: true,
      description:
        "Why it was left as it was, or, brought back by an Undo, why it is not live again."

    attribute :live_again, :boolean do
      allow_nil? false
      public? true
      default false
      description "The Undo of an archive brought it back live, as it was."
    end
  end

  relationships do
    belongs_to :site, MishkaCmsCore.Runtime.Site do
      domain MishkaCmsCore.Runtime
      read_action :read_any
      allow_nil? false
      public? true
    end

    belongs_to :work, MishkaAutomation.BulkWork, allow_nil?: false, public?: true
  end
end
