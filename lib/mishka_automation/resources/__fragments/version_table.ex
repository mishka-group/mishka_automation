# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.VersionTable do
  @moduledoc """
  The Versions tab of the workflow builder's History sheet (`MishkaAutomationWeb.Builder.VersionsTab`)
  over `MishkaAutomation.Version`: one workflow's versions, newest first, each its number, the note
  it was published with, who and when, and the Live chip (`live?`). Its row actions are the
  builder's: Look at it (`snapshot_look`), Use it as the draft (`snapshot_use`) and Roll back,
  which the tab asks why first.

  `:in_builder` reads one workflow's versions a page at a time, and `:master_for_workflow` the same
  in any site, for a master on All sites.

  The view `:cards` is the Versions tab of a workflow's page (`MishkaAutomationWeb.Workflow.Tabs.Versions`,
  drawn by `MishkaAutomationWeb.Templates.VersionCards`): its own read (`:cards`) and its own pages
  (`MishkaAutomationWeb.Workflow.VersionReads` and `VersionPages`), kept to the hidden `workflow` and
  `site` filters its mount fixes.

  A row names who published it by `published_by_text`. A master reads across sites with no tenant,
  where the calculation's own load would read the versions again without one, so the read fills
  the text itself with one query for the page (`Preparations.PublisherText`), a master's name
  included.

  The table is live (`realtime`): a version published or restored in another tab comes in at the
  top, and the Live chip moves when the workflow's live version changes
  (`also MishkaAutomation.Workflow`, `live_versions/1`), reading only the two rows it moves between.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Builder.VersionsTab

  actions do
    read :in_builder do
      description "One workflow's versions, the newest first, a page at a time: the builder's tab."
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      prepare build(sort: [number: :desc])
    end

    read :cards do
      description "One workflow's versions, the newest first, a page at a time, each with what it changed, its share, and what the reader may do: the Versions tab of a workflow's page."
      pagination offset?: true, countable: true, default_limit: 6, required?: false
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))

      prepare build(
                sort: [number: :desc],
                load: [:changes, :published_by_text, :share, :actor_role, :workflow_state]
              )
    end

    read :master_for_workflow do
      description "One workflow's versions in any site, the newest first: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      argument :workflow_id, :uuid, allow_nil?: false
      filter expr(workflow_id == ^arg(:workflow_id))
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      prepare build(sort: [number: :desc])
      prepare MishkaAutomation.Resources.Preparations.PublisherText
    end

    read :master_get do
      description "One version in any site: a master on All sites, as a live row is read again."
      multitenancy :bypass
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}
      prepare MishkaAutomation.Resources.Preparations.PublisherText
    end
  end

  calculations do
    calculate :live?, :boolean, expr(workflow.live_version_id == id) do
      public? true
      description "Whether new runs of its workflow use it."
    end

    calculate :actor_role, :atom, expr(workflow.actor_role) do
      description "The role the reader holds in the project of its workflow, nil for none."
    end

    calculate :workflow_state, :atom, expr(workflow.state) do
      description "The state of its workflow: nothing starts or changes an archived one."
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :builder_versions
        route "/admin/dashboard/automation/workflows"
        stream_name :builder_versions
      end

      source do
        actions do
          read {:master_for_workflow, :in_builder}
          get {:master_get, :read}
        end

        preload do
          always [:live?, :shares]
          tenant [:published_by_text]
        end
      end

      columns do
        column :number do
          static true

          requires [
            :id,
            :number,
            :note,
            :published_at,
            :published_by_text,
            :live?,
            :candidate,
            :shares
          ]

          label fn -> dgettext("mishka_gervaz", "Version") end
          render &VersionsTab.version_cell/1

          ui do
            width "minmax(150px,1fr)"
          end
        end
      end

      filters do
        filter :workflow, :text do
          visible false

          apply fn query, value, _assigns ->
            Ash.Query.set_argument(query, :workflow_id, value)
          end
        end

        filter :site, :text do
          visible false
          apply fn query, _value, _assigns -> query end
        end
      end

      view :cards do
        show_total true

        columns do
          column :number do
            label fn -> dgettext("mishka_gervaz", "Version") end
          end
        end
      end

      data_loader do
        pagination MishkaAutomationWeb.Workflow.VersionPages
        tenant MishkaAutomationWeb.Workflow.VersionReads
      end

      row_actions do
        action :look do
          type :event
          event "look_at_version"
          render &VersionsTab.look_button/1
        end

        action :use do
          type :event
          event "use_version"
          render &VersionsTab.use_button/1
        end

        action :roll_back do
          type :event
          event "roll_back_version"
          render &VersionsTab.roll_back_button/1
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:version"
        events ["created"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.Workflow do
          events ["updated"]
          rows &MishkaAutomation.Resources.Fragments.VersionTable.live_versions/1
        end
      end

      pagination do
        type :numbered
        page_size 20
        max_page_size 50
      end

      url_sync do
        mode :read_only
        params [:filters]
        prefix "bv"
      end

      empty_state message:
                    dgettext_noop(
                      "mishka_gervaz",
                      "Not published yet. The first publish makes v1."
                    ),
                  icon: "document"

      error_state message: dgettext_noop("mishka_gervaz", "The versions could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  @doc """
  The versions whose chip a workflow's update moves: the one that was live and the one that is now, and those
  that took a share of the runs, and none when both stay, so a rename or a pause reads no row.
  """
  @spec live_versions(Ash.Notifier.Notification.t()) :: [String.t()] | nil
  def live_versions(%{data: %{live_version_id: _live} = now, changeset: %{data: was}}) do
    case {stands(was), stands(now)} do
      {same, same} -> nil
      {before, after_it} -> (before ++ after_it) |> Enum.reject(&is_nil/1) |> Enum.uniq()
    end
  end

  def live_versions(_notification), do: nil

  defp stands(workflow), do: [workflow.live_version_id, workflow.candidate_version_id]
end
