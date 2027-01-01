# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.StepType.Tabs.Runs do
  @moduledoc """
  The Recent runs tab of One step type (#63, #35): the latest steps of the type the site's runs made, or
  for a master on All sites every site's with its name and a Site filter, newest first, each with its run's number and workflow and how it ended, each opening the
  run, as a full-width gervaz table (`MishkaAutomation.StepRun`'s `:of_step_type`) that reads the
  next 20 on "Load more".

  The steps are the site's, read as the person on their site (the page opens only for the library
  or workflow area, which the read allows, as the page's numbers are
  `MishkaAutomation.StepType.Page.Numbers`); a master on All sites reads them through
  `:master_of_step_type`.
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
        title={gettext("Recent runs that used it")}
        sub={gettext("The latest steps of this type, newest first. Press one to open its run.")}
        class="overflow-hidden"
        body_class="pt-3"
        testid="step-type-runs"
      >
        <.live_component
          module={MishkaGervaz.Table.Web.Live}
          id={"step-type-runs-" <> @record.key}
          resource={MishkaAutomation.StepRun}
          current_user={@actor}
          filters={%{step_type: @record.key}}
        />
      </Components.card>
    </div>
    """
  end
end
