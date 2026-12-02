# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Runs.Show do
  @moduledoc """
  One run's page (#57) at `/admin/dashboard/automation/runs/:id`, the step and the tab of its
  record in the address (`?step=`, `?tab=`). Today it is the page's gate, the site pick, the run
  read for the person (a run they may not read, or none, is "not here"), its head on the core's
  record frame (`MishkaCmsCoreWeb.Live.Admin.RecordPage`): "Run #48,214" with its state, under
  its workflow's name, and one empty panel.

  The tabs of a step's record are the parts of `automation.run`'s `:tab` slot
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`); its other slots are `:fact`, `:panel` and
  `:header_action`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.runs.show")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.Run
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Words
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: gettext("Run"), run: nil)}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    new_socket =
      case read(id, socket.assigns.current_user) do
        {:ok, %Run{} = run} -> assign(socket, page_title: Words.number(run), run: run)
        _not_here -> assign(socket, :run, nil)
      end

    {:noreply, new_socket}
  end

  defp read(id, user) do
    with {:ok, %Run{} = run} <- Ash.get(Run, id, action: :read_any, actor: user),
         {:ok, %Run{} = loaded} <-
           Ash.load(run, [:shown_state, :started_by_text, workflow: [:name]],
             actor: user,
             tenant: run.site_id
           ) do
      {:ok, loaded}
    end
  end

  @impl true
  def render(%{run: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="run-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <RecordPage.not_here
        title={gettext("This run is not here")}
        text={gettext("It may have been deleted, or it belongs to a project you cannot see.")}
        back={gettext("Back to Runs")}
        navigate="/admin/dashboard/automation/runs"
      />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div data-testid="run-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <RecordPage.frame
        title={gettext("Run %{number}", number: Words.number(@run))}
        title_class={Components.serif_font()}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Workflows"), navigate: "/admin/dashboard/automation/workflows"},
          %{
            label: @run.workflow.name,
            navigate: MishkaAutomationWeb.Routes.workflow_path(@run.workflow_id)
          },
          %{label: gettext("Run")}
        ]}
      >
        <:pill><Components.run_pill state={@run.shown_state} /></:pill>
        <:sub>{gettext("Started by %{who}.", who: Words.started_by(@run))}</:sub>
        <Components.card testid="run-page-panel">
          <Components.list_state
            status={:empty}
            title={gettext("Nothing to show yet")}
            text={gettext("What each step of this run did shows here.")}
          />
        </Components.card>
      </RecordPage.frame>
    </div>
    """
  end
end
