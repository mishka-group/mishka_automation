# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.MemoryWorkflow do
  @moduledoc """
  The rows of the Control room's Memory runs part (#142): one a workflow whose live version runs
  in memory, with its memory state, its site's (`site_state`, from the settings cache, which
  overrides the workflow's when it is stricter), its cap and this node's numbers at the read. It keeps nothing:
  its read (`Ash.DataLayer.Simple`) reads the workflows in one query and hands them to the data
  layer, which searches, sorts and pages them, in the LiveView's own process (gervaz's
  `read_in_process`). It is its own resource because a resource has one gervaz table, and
  `MishkaAutomation.Workflow`'s is the Workflows list.

  A site's admin reads their own site's memory workflows, with no site name; a master reads every
  site's on All sites, or one picked site's, each row naming its site on a line under the
  workflow (`site_name`, from the site cache, no query). The numbers of every node
  reach each row each second after the read (`MishkaAutomation.Memory.Level`,
  `MishkaAutomationWeb.Control.Memory`); a change of a workflow (its state, its cap, its mode)
  reads its row again on the workflows' topic.
  """

  use Ash.Resource,
    domain: MishkaAutomation,
    extensions: [MishkaGervaz.Resource],
    primary_read_warning?: false,
    fragments: [MishkaAutomation.Resources.Fragments.SiteFilter]

  use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Memory.{Admission, Control, Stats}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Runtime.States.SiteState

  @fields [:id, :site_id, :name, :memory_state, :memory_at_once]

  mishka_gervaz do
    table do
      identity do
        name :memory_workflows
        route "/admin/dashboard/automation/control"
        stream_name :memory_workflows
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
        default_sort name: :asc
        column :name
      end

      filters do
        filter :q, :text do
          fields [:name]

          ui do
            label fn -> dgettext("mishka_gervaz", "Search") end
            placeholder fn -> dgettext("mishka_gervaz", "Search by workflow…") end
          end
        end
      end

      realtime do
        pubsub MishkaCmsCore.PubSub
        prefix "automation:workflow"

        visible fn record, user -> is_nil(user.site_id) or record.site_id == user.site_id end
      end

      pagination do
        type :load_more
        page_size 20
        max_page_size 50
      end

      url_sync do
        enabled false
      end

      empty_state message:
                    dgettext_noop(
                      "mishka_gervaz",
                      "No workflow runs in memory yet. A workflow's Settings switch it to memory."
                    ),
                  filtered_message: dgettext_noop("mishka_gervaz", "No workflow matches."),
                  icon: "bolt"

      error_state message:
                    dgettext_noop("mishka_gervaz", "The memory workflows could not be read."),
                  retry_label: dgettext_noop("mishka_gervaz", "Try again")

      presentation do
        template MishkaAutomationWeb.Templates.MemoryRows
        ui_adapter MishkaAutomationWeb.UIAdapter
      end
    end
  end

  actions do
    read :read do
      description "The memory workflows the actor may see, with this node's numbers: one query."
      primary? true

      pagination offset?: true,
                 required?: false,
                 countable: false,
                 default_limit: 20,
                 max_page_size: 50

      prepare fn query, context ->
        query
        |> Ash.DataLayer.Simple.set_data(__MODULE__.rows(context.actor))
        |> Ash.Query.after_action(&__MODULE__.shown/2)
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
    attribute :site_name, :string, public?: true
    attribute :name, :string, public?: true
    attribute :memory_state, :atom, public?: true
    attribute :site_state, :atom, public?: true, default: :on
    attribute :memory_at_once, :integer, public?: true
    attribute :in_flight, :integer, public?: true, default: 0
    attribute :counts, :map, public?: true, default: %{}
  end

  @doc """
  Tells the page that read them which rows its table draws, `{:memory_rows_shown, ids, page?}`:
  the read runs in the page's own process, and a read of a page (`page?`) replaces what was
  drawn, while another read (a row read again) only adds to it. The Control room sends each
  second's numbers only to those rows (`MishkaAutomationWeb.Control.Memory`).
  """
  @spec shown(Ash.Query.t(), [struct()]) :: {:ok, [struct()]}
  def shown(query, records) do
    send(self(), {:memory_rows_shown, Enum.map(records, & &1.id), query.page not in [nil, false]})
    {:ok, records}
  end

  @doc """
  The rows `actor` may see: their site's memory workflows, or every site's for a master on All
  sites, of the sites memory runs are on for, with this node's runs in flight and counts. No actor
  reads nothing.
  """
  @spec rows(map() | nil) :: [struct()]
  def rows(nil), do: []

  def rows(actor) do
    in_flight = Admission.workflows()
    counts = Stats.by_site()
    names = if AdminSite.master?(actor), do: site_names(), else: %{}

    on =
      MapSet.new(List.wrap(MishkaCmsCore.Settings.get(MishkaAutomation.Memory.sites_key(), [])))

    workflows = actor |> workflows() |> Enum.filter(&MapSet.member?(on, &1.site_id))

    site_states =
      workflows |> Enum.map(& &1.site_id) |> Enum.uniq() |> Map.new(&{&1, Control.site_state(&1)})

    workflows
    |> Enum.map(fn workflow ->
      site_counts = Map.get(counts, workflow.site_id, %{})

      struct(__MODULE__,
        id: workflow.id,
        site_id: workflow.site_id,
        site_name: names[workflow.site_id],
        name: workflow.name,
        memory_state: workflow.memory_state,
        site_state: site_states[workflow.site_id],
        memory_at_once: workflow.memory_at_once,
        in_flight: in_flight |> Map.get(workflow.site_id, %{}) |> Map.get(workflow.id, 0),
        counts: Map.get(site_counts, workflow.id, %{})
      )
    end)
  end

  defp workflows(%{site_id: nil} = actor) do
    MishkaAutomation.Workflow
    |> Ash.Query.for_read(:read_any, %{}, actor: actor)
    |> query()
    |> Ash.read!(actor: actor)
  end

  defp workflows(actor) do
    MishkaAutomation.Workflow
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: actor.site_id)
    |> query()
    |> Ash.read!(actor: actor, tenant: actor.site_id)
  end

  defp query(query) do
    query
    |> Ash.Query.filter(live_mode == :memory and listed)
    |> Ash.Query.select(@fields)
  end

  defp site_names,
    do: Map.new(SiteState.get_active_sites(), &{&1.id, &1.name})
end
