# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Fragments.ProjectAdmin do
  @moduledoc """
  The Projects page (`MishkaAutomationWeb.Live.Admin.Dashboard.Projects.Index`) of
  `MishkaAutomation.Project` as mishka_gervaz declares it: its table, its two reads and its form.

  ## The reads

  `:list` reads the projects of one site, `:master_list` those of every site for a master on All
  sites; both page, count and load what a row draws (`workflow_count`, `open_workflow_count`, `member_count`).

  ## The table

  One row per project the person may read, by name: its name and what it is for (with its site's
  chip for a master on All sites), how many workflows it holds and how many people have a role in
  it. Each row has People, Rename and, while it holds no workflow, Delete: events the page answers.

  The table is live (`realtime`): a project made, renamed or deleted anywhere comes in, changes in
  place or leaves (`automation:project:<site_id>:changed`, every site's for a master on All
  sites), and a row's counts follow its workflows (`also MishkaAutomation.Workflow`,
  `workflow_projects/1`) and its people (`also MishkaAutomation.ProjectMember`). Only the rows a
  change touches are read again.

  ## The form

  "New project" and Rename: its name and what it is for. Like every admin form of the CMS it runs a
  master's actions for a master on All sites (`:master_create`, `:master_update`, `:master_get`)
  and the site's own for anyone else: a master picks the site of a new project in the Site field
  (`site_id`, restricted to masters, on create only), whatever number of sites there is.
  """

  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [MishkaGervaz.Resource]
  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Helpers.SiteField
  alias MishkaAutomationWeb.Projects.Cells

  @square "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#ecebe6] bg-[#faf9f6] p-0 text-[#5c5a54] [&>.lbl]:sr-only"
  @square_danger "mk-b2 flex! h-[30px] w-[30px] flex-none items-center justify-center rounded-lg border border-[#f0dcd8] bg-[#fdf3f1] p-0 text-[#c0473d] [&>.lbl]:sr-only"

  actions do
    read :list do
      description "The projects of one site, by name, with their counts: the Projects page."
      pagination offset?: true, countable: true, default_limit: 20, required?: false

      prepare build(
                load: [:workflow_count, :open_workflow_count, :member_count],
                sort: [name: :asc]
              )
    end

    read :master_list do
      description "The projects of every site at once: a master on All sites."
      multitenancy :bypass
      pagination offset?: true, countable: true, default_limit: 20, required?: false
      validate {MishkaCmsCore.Runtime.Resources.Validations.TenantContext, require_master: true}

      prepare build(
                load: [:workflow_count, :open_workflow_count, :member_count, :site],
                sort: [name: :asc]
              )
    end
  end

  mishka_gervaz do
    table do
      identity do
        name :projects
        route "/admin/dashboard/automation/projects"
        stream_name :projects
      end

      source do
        actions do
          read {:master_list, :list}
          get {:master_list, :list}
        end
      end

      columns do
        column :name do
          static true
          requires [:id, :name, :slug, :description, :site_id, :site]
          label fn -> dgettext("mishka_gervaz", "Project") end
          render &Cells.name/2

          ui do
            width "minmax(220px,2fr)"
          end
        end

        column :workflow_count do
          static true
          requires [:id, :workflow_count, :open_workflow_count]
          label fn -> dgettext("mishka_gervaz", "Workflows") end
          render &Cells.workflows/1
        end

        column :member_count do
          static true
          requires [:id, :member_count]
          label fn -> dgettext("mishka_gervaz", "People") end
          render &Cells.people/1
        end
      end

      filters do
        filter :q, :text do
          apply fn query, value, _assigns ->
            Ash.Query.filter(query, contains(string_downcase(name), ^String.downcase(value)))
          end

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by name…") end
          end
        end
      end

      row_actions do
        action :people do
          type :event
          event "project_people"

          ui do
            label fn -> dgettext("mishka_gervaz", "People") end
            icon "users"
            class @square
          end
        end

        action :rename do
          type :event
          event "project_rename"

          ui do
            label fn -> dgettext("mishka_gervaz", "Rename") end
            icon "edit"
            class @square
          end
        end

        action :delete do
          type :event
          event "project_delete"
          visible fn record, _state -> record.workflow_count == 0 end

          ui do
            label fn -> dgettext("mishka_gervaz", "Delete") end
            icon "trash"
            class @square_danger
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:project"
        events ["changed"]

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end

        also MishkaAutomation.Workflow do
          rows &MishkaAutomation.Resources.Fragments.ProjectAdmin.workflow_projects/1
        end

        also MishkaAutomation.ProjectMember do
          events ["changed"]
          rows fn notification -> notification.data.project_id end
        end
      end

      pagination do
        type :numbered
        page_size 20
        max_page_size 50
      end

      empty_state message: dgettext_noop("mishka_gervaz", "No project yet"),
                  filtered_message: dgettext_noop("mishka_gervaz", "No project matches"),
                  icon: "folder"

      error_state message: dgettext_noop("mishka_gervaz", "The projects could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end

    form do
      identity do
        name :project
      end

      source do
        actions do
          create {:master_create, :create}
          update {:master_update, :update}
          read {:master_get, :read}
        end
      end

      groups do
        group :what do
          fields [:site_id, :name, :description]
        end
      end

      fields do
        field :site_id, :relation do
          display_field :name
          search_field :name
          mode :search
          restricted true
          show_on :create

          ui do
            label &SiteField.label/0
          end
        end

        field :name, :text do
          required true
          max_length 60

          ui do
            label fn -> dgettext("mishka_gervaz", "Name") end
            placeholder fn -> dgettext("mishka_gervaz", "Content") end

            description fn ->
              dgettext(
                "mishka_gervaz",
                "Its people decide who may see, run and change the workflows in it."
              )
            end
          end
        end

        field :description, :text do
          max_length 200

          ui do
            label fn -> dgettext("mishka_gervaz", "What it is for") end
            placeholder fn -> dgettext("mishka_gervaz", "What the workflows in it are for") end
          end
        end
      end

      hooks do
        on_error &MishkaAutomationWeb.Meanwhile.on_error/2
      end
    end
  end

  @doc """
  The projects whose Workflows count a workflow's notification changes: its project when it is
  made, archived, brought back or deleted, the one it left and the one it joined when it moves, and
  none for any other update, so a rename or a pause reads no row.
  """
  @spec workflow_projects(Ash.Notifier.Notification.t()) :: String.t() | [String.t()] | nil
  def workflow_projects(%{
        action: %{type: :update},
        data: %{project_id: project_id},
        changeset: %{data: %{project_id: project_id, state: state}}
      })
      when state != :archived,
      do: nil

  def workflow_projects(%{
        action: %{type: :update},
        data: %{project_id: joined},
        changeset: %{data: %{project_id: left}}
      })
      when left != joined,
      do: [left, joined]

  def workflow_projects(%{data: %{project_id: project_id}}), do: project_id
end
