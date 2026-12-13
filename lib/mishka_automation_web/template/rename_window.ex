# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.RenameWindow do
  @moduledoc """
  "Rename and describe" in the menu of a saved template's card on the Templates page (#110): a
  window with the update mode of the gervaz form of `MishkaAutomation.SavedTemplate` (its name and
  what it is for) on the template `entry` chosen.

  The page draws it while a template is chosen, opens and closes it with
  `MishkaCmsCoreWeb.Live.Admin.Windows` (its close button, backdrop and Escape ask the page, which
  asks before it drops what was typed) and answers the form's
  `{:form_saved, :update, %MishkaAutomation.SavedTemplate{}}`. The save is the resource's `:rename`
  action, so its policies decide who may, not this window.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SavedTemplate
  alias MishkaAutomation.Template
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @window "template-rename-window"

  @doc "The id of the window."
  @spec window() :: String.t()
  def window, do: @window

  @doc "The window for the saved template `entry`."
  attr(:entry, :map, required: true)
  attr(:context, :map, required: true)
  attr(:round, :integer, required: true, doc: "starts the form over when it changes")

  def window(assigns) do
    %SavedTemplate{id: id} = Template.saved_row(assigns.entry)

    assigns =
      assign(assigns, id: @window, row_id: id, form_id: "template-rename-#{id}-#{assigns.round}")

    ~H"""
    <div data-testid="template-rename-window">
      <UIAdapter.window
        id={@id}
        icon="edit"
        title={gettext("Rename and describe \"{$name}\"", name: @entry.name)}
        sub={gettext("Workflows already made from it keep their own name.")}
        request_close={Windows.ask_close(@id)}
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={SavedTemplate}
          record_id={@row_id}
          current_user={@context.actor}
          submit={:external}
          notify_dirty
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(@id)}
            data-testid="template-rename-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="template-rename-save"
          >
            {gettext("Save")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end
end
