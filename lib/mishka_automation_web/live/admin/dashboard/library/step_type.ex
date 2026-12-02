# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.Library.StepType do
  @moduledoc """
  One step type's page (#63) at `/admin/dashboard/automation/library/steps/:key`, its tab in the
  address (`?tab=`). It opens from a step's type name (the builder, One workflow, One run) until a
  Library page exists, and keeps Workflows marked. Today it is the page's gate, the site pick, the
  step type found by its key (`MishkaAutomation.StepTypes.fetch/1`; an unknown key is "not here"),
  its head on the core's record frame (`MishkaCmsCoreWeb.Live.Admin.RecordPage`) and one empty
  panel.

  Its tabs are the parts of `automation.step_type`'s `:tab` slot
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`); its other slots are `:header_action` and `:fact`.
  """

  use MishkaCmsCore.ExtensionLiveView

  on_mount(
    {MishkaCmsCore.LiveUserAuth,
     {:require_permission, MishkaAutomationWeb.SidebarMenu.permissions("automation.library.step")}}
  )

  on_mount(MishkaCmsCore.Accounts.AdminSite)

  alias MishkaAutomation.{StepType, StepTypes}
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCoreWeb.Live.Admin.RecordPage

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: gettext("Step type"), step_type: nil)}
  end

  @impl true
  def handle_params(%{"key" => key}, _uri, socket) do
    new_socket =
      case StepTypes.fetch(key) do
        {:ok, module} ->
          info = StepType.info(module)
          assign(socket, page_title: info.label, step_type: info)

        :error ->
          assign(socket, :step_type, nil)
      end

    {:noreply, new_socket}
  end

  @impl true
  def render(%{step_type: nil} = assigns) do
    ~H"""
    <div class="flex flex-col gap-4" data-testid="step-type-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <RecordPage.not_here
        title={gettext("This step type is not here")}
        text={gettext("The extension that added it may be off or removed.")}
        back={gettext("Back to Workflows")}
        navigate="/admin/dashboard/automation/workflows"
      />
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div data-testid="step-type-page">
      <Components.design_styles nonce={assigns[:csp_nonce]} />
      <RecordPage.frame
        title={@step_type.label}
        title_class={Components.serif_font()}
        trail={[
          %{label: gettext("Automation"), navigate: "/admin/dashboard/automation"},
          %{label: gettext("Library")},
          %{label: gettext("Step type")}
        ]}
      >
        <:sub>{@step_type.summary}</:sub>
        <Components.card testid="step-type-page-panel">
          <Components.list_state
            status={:empty}
            title={gettext("Nothing to show yet")}
            text={
              gettext(
                "What this step type does, its settings and the workflows that hold it show here."
              )
            }
          />
        </Components.card>
      </RecordPage.frame>
    </div>
    """
  end
end
