# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Template.SaveWindow do
  @moduledoc """
  "Save as a template" on One workflow (#56, #34): the window of the gervaz form of
  `MishkaAutomation.SavedTemplate` (name, what it is for, what its setup asks, and for a master
  "Every site of this install"), drawn by One workflow as a `:banner` part and opened by the
  `:menu_item` part `save_template` (`MishkaAutomation.Hooks.SaveTemplate`).

  The form's `after_save` hook (`saved/2`) says so in a toast whose link opens the template under
  "Saved here", and closes the window through this component (`send_update/2`), so One workflow
  needs no code of its own for it. The same form renames a saved template on the Templates page
  (`MishkaAutomationWeb.Template.RenameWindow`), where the hook does nothing.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.SavedTemplate
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias MishkaGervaz.Toast

  @window "workflow-save-template-window"
  @id "workflow-banner-save_template"

  @doc "The id of the window."
  @spec window() :: String.t()
  def window, do: @window

  @impl true
  def mount(socket), do: {:ok, assign(socket, round: 0)}

  @impl true
  def update(%{saved: true}, socket) do
    new_socket =
      socket
      |> Windows.close(@window)
      |> assign(:round, socket.assigns.round + 1)

    {:ok, new_socket}
  end

  def update(assigns, socket),
    do: {:ok, assign(socket, Map.take(assigns, [:id, :record, :context]))}

  @doc """
  The form's `after_save` hook: a toast with the way to "Saved here", and the window closed.
  """
  @spec saved(SavedTemplate.t(), map()) :: :ok
  def saved(_record, %{mode: :update}), do: :ok

  def saved(%SavedTemplate{name: name}, _state) do
    Toast.send_toast(:ok, gettext(~s("%{name}" was saved as a template.), name: name),
      navigate:
        "/admin/dashboard/automation/templates?" <>
          URI.encode_query(%{"cat" => MishkaAutomation.Template.saved_group()}),
      link_label: gettext("See it")
    )

    send_update(__MODULE__, id: @id, saved: true)
    :ok
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, window: @window, form_id: "workflow-save-template-#{assigns.round}")

    ~H"""
    <div data-testid="workflow-save-template">
      <UIAdapter.window
        id={@window}
        icon="copy"
        title={gettext(~s(Save "%{name}" as a template), name: @record.name)}
        sub={
          gettext(
            "Its steps and settings are kept, never a secret. A step that signs in asks for its connection when the template is used."
          )
        }
        request_close={Windows.ask_close(@window)}
      >
        <.live_component
          module={MishkaGervaz.Form.Web.Live}
          id={@form_id}
          resource={SavedTemplate}
          current_user={@context.actor}
          submit={:external}
          defaults={
            %{
              workflow_id: @record.id,
              name: @record.name,
              description: description(@record),
              asks: ["approver"]
            }
          }
          notify_dirty
        />
        <:footer>
          <span class="flex-auto"></span>
          <Components.action_button
            phx-click={Windows.ask_close(@window)}
            data-testid="save-template-cancel"
          >
            {gettext("Cancel")}
          </Components.action_button>
          <Components.action_button
            variant={:primary}
            type="submit"
            form={@form_id <> "-form"}
            data-testid="save-template-save"
          >
            {gettext("Save the template")}
          </Components.action_button>
        </:footer>
      </UIAdapter.window>
    </div>
    """
  end

  defp description(%{draft: %{"meta" => %{"description" => text}}}) when is_binary(text), do: text
  defp description(_workflow), do: nil
end
