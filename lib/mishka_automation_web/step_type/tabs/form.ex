# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.Form do
  @moduledoc """
  The Its form tab of One step type (#63): every field of its settings form as a gervaz table
  (`MishkaAutomation.StepTypeField`: field and its name in the settings, kind, needed, the value it
  starts with, rule or help), "Try the form" and the line on the three things every step has. A
  missing step type has no form yet.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.StepTypeField
  alias MishkaAutomationWeb.Components

  @impl true
  def update(assigns, socket) do
    new_socket = assign(socket, record: assigns.record, actor: assigns.context[:actor])
    {:ok, new_socket}
  end

  @impl true
  def render(%{record: %{missing?: true}} = assigns) do
    ~H"""
    <div data-testid="step-type-form">
      <Components.card title={gettext("Its settings form")} testid="step-type-no-form">
        <Components.list_state
          status={:empty}
          title={gettext("There is no form yet")}
          text={
            gettext(
              "The form is built from the schema that the plugin brings. Install the plugin and it shows here."
            )
          }
        />
      </Components.card>
    </div>
    """
  end

  def render(assigns) do
    ~H"""
    <div data-testid="step-type-form">
      <Components.card
        title={gettext("Its settings form, built from its schema")}
        sub={
          gettext(
            "A plugin developer writes the schema once. The builder draws this form from it, with the checks."
          )
        }
        class="overflow-hidden"
        body_class="pt-3"
      >
        <:tools>
          <Components.action_button
            variant={:primary}
            icon="edit"
            phx-click="part"
            phx-value-kind="header_action"
            phx-value-key="try"
            data-testid="step-type-try-form"
          >
            {gettext("Try the form")}
          </Components.action_button>
        </:tools>
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={"step-type-fields-" <> @record.key}
          resource={StepTypeField}
          current_user={@actor}
          filters={%{step_type: @record.key}}
        />
        <p class="m-0 border-t border-[#f0efea] px-5 py-3 text-xs font-medium text-[#6f6d68]">
          {gettext(
            "Every step also has a name, a name for its output and a rule for failure. Those three are the same for all step types."
          )}
        </p>
      </Components.card>
    </div>
    """
  end
end
