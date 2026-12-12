# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.UsedBy do
  @moduledoc """
  The Used by tab of One step type (#63): the workflows of the site that hold a step of the type,
  newest change first, each opening One workflow, with its trigger, project, level and state, or
  "Cannot publish" for a missing step type, as a full-width gervaz table
  (`MishkaAutomation.StepTypeWorkflow`) that reads the next 20 on "Load more".

  A master on All sites has no site to read and is asked to pick one: the table is not mounted.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Components

  @impl true
  def update(assigns, socket) do
    new_socket =
      assign(socket,
        record: assigns.record,
        actor: assigns.context[:actor]
      )

    {:ok, new_socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div>
      <Components.card
        title={gettext("Workflows that use it")}
        sub={
          if @record.missing?,
            do: gettext("These cannot publish a new version until the plugin is installed."),
            else: gettext("Press one to open it.")
        }
        class="overflow-hidden"
        body_class="pt-3"
        testid="step-type-used"
      >
        <Components.list_state
          :if={is_nil(@record.site_id)}
          status={:empty}
          title={gettext("Pick a site")}
          text={gettext("Pick a site in the top bar to see its workflows.")}
          testid="step-type-used-pick-site"
        />
        <.live_component
          :if={@record.site_id}
          module={MishkaGervaz.Table.Web.Live}
          id={"step-type-used-" <> @record.key}
          resource={MishkaAutomation.StepTypeWorkflow}
          current_user={@actor}
          filters={%{step_type: @record.key}}
        />
      </Components.card>
    </div>
    """
  end
end
