# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.Form do
  @moduledoc """
  The Its form tab of One step type (#63): every field of its settings form (field, kind, needed,
  rule or help, `MishkaAutomation.StepType.Page.Fields`), "Try the form" and the line on the three
  things every step has. A missing step type has no form yet.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.StepType.Parts

  @impl true
  def update(assigns, socket), do: {:ok, assign(socket, record: assigns.record)}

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
        <Parts.field_table :if={@record.fields != []} rows={@record.fields} />
        <Components.list_state
          :if={@record.fields == []}
          status={:empty}
          title={gettext("No settings")}
          text={gettext("A step of this type has nothing to set up.")}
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
