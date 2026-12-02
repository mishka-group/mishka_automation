# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Workflows.Show do
  @moduledoc """
  One workflow's page (#56) at `/admin/dashboard/automation/workflows/:id`, its tab in the address
  (`?tab=`). Today it is the page's gate, the site pick, the workflow read for the person (a
  workflow they may not read, or none, is "not here"), its head on the core's record frame
  (`MishkaCmsCoreWeb.Live.Admin.RecordPage`) and one empty panel.

  Its tabs are the parts of `automation.workflow`'s `:tab` slot
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`), Automation's own and another extension's alike; the
  chosen one is drawn in the panel. Its other slots are `:header_action`, `:menu_item`, `:fact`,
  `:panel` and `:banner`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission,
      MishkaAutomationWeb.SidebarMenu.permissions("automation.workflows.show")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Workflow
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCoreWeb.Live.Admin.{PageParts, RecordPage}

  @page "automation.workflow"

  @impl true
  def mount(_params, _session, socket) do
    new_socket =
      socket
      |> assign(page_title: gettext("Workflow"), workflow: nil, tabs: [], tab: nil)
      |> MishkaGervaz.Toast.attach()

    {:ok, new_socket}
  end

  # Track E: what the page does not handle goes to the shown tab, as the Settings page hands its
  # part (`heard:`): a tab's gervaz form saved, an Undo pressed, a broadcast it follows.
  @impl true
  def handle_info(message, %{assigns: %{tab: %PageParts.Part{component: tab, key: key}}} = socket)
      when tab != nil do
    send_update(tab, id: "workflow-tab-" <> key, heard: message)
    {:noreply, socket}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  @impl true
  def handle_params(%{"id" => id} = params, _uri, socket) do
    user = socket.assigns.current_user

    new_socket =
      case Ash.get(Workflow, id,
             action: :read_any,
             actor: user,
             load: [:shown_state, project: [:name]]
           ) do
        {:ok, workflow} ->
          context = %{actor: user, site_id: workflow.site_id, record: workflow}
          tabs = PageParts.all(@page, :tab, context)

          assign(socket,
            page_title: workflow.name,
            workflow: workflow,
            context: context,
            params: Map.take(params, ["tab"]),
            tabs: tabs,
            tab: RecordPage.tab(tabs, params)
          )

        {:error, _not_here} ->
          assign(socket, workflow: nil, tabs: [], tab: nil)
      end

    {:noreply, new_socket}
  end

  @impl true
  def render(%{workflow: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="workflow-page">
      <MishkaGervaz.Toast.toasts toasts={@gervaz_toasts} ui={MishkaAutomationWeb.UIAdapter} />
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <RecordPage.not_here
        title={gettext("This workflow is not here")}
        text={gettext("It may have been deleted, or it belongs to a project you cannot see.")}
        back={gettext("Back to Workflows")}
        navigate="/admin/dashboard/automation/workflows"
      />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div data-testid="workflow-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <MishkaGervaz.Toast.toasts toasts={@gervaz_toasts} ui={MishkaAutomationWeb.UIAdapter} />
      <RecordPage.frame
        title={@workflow.name}
        title_class={Components.serif_font()}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Workflows"), navigate: "/admin/dashboard/automation/workflows"},
          %{label: @workflow.project.name}
        ]}
        tabs={
          RecordPage.tab_links(
            @tabs,
            @workflow,
            MishkaAutomationWeb.Routes.workflow_path(@workflow.id),
            @params
          )
        }
        tab={@tab && @tab.key}
      >
        <:pill><Components.state_pill state={@workflow.shown_state} /></:pill>
        <:sub :if={description(@workflow)}>{description(@workflow)}</:sub>
        <Components.card testid="workflow-page-panel">
          <PageParts.part
            :if={@tab}
            part={@tab}
            id={"workflow-tab-" <> @tab.key}
            record={@workflow}
            context={@context}
          />
          <Components.list_state
            :if={!@tab}
            status={:empty}
            title={gettext("Nothing to show yet")}
            text={gettext("This workflow's overview, runs and settings show here.")}
          />
        </Components.card>
      </RecordPage.frame>
    </div>
    """
  end

  defp description(%{draft: %{"meta" => %{"description" => text}}})
       when is_binary(text) and text != "",
       do: text

  defp description(_workflow), do: nil
end
