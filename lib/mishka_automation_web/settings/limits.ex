# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Limits do
  @moduledoc """
  The Limits part of the Settings page (#31): every row of `MishkaAutomation.Settings.SiteLimits` for the
  site the page shows (every site's on All sites), edited in place and saved together through one
  gervaz form (`MishkaAutomation.Settings.LimitsForm`).

  The rows are drawn two to a line (`MishkaAutomationWeb.FieldTypes.LimitRows`); a changed row has
  the amber edge, and while the form holds changes the head says "Changes not saved"; Discard
  starts it over, Save the limits saves every row at once ("Nothing changed." when nothing did),
  and "Back to the defaults" asks first, then removes the site's own values so it reads every
  site's limits again (on All sites, every site's values, so the ones Automation ships with hold;
  `MishkaAutomation.Settings.SiteLimits.reset/3`). On All sites the save says the limits hold for
  every site that has not set its own. When another admin saves the same limits meanwhile, the card says so instead of
  overwriting what is being typed; with nothing typed it shows theirs at once.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Settings.LimitsForm
  alias MishkaAutomation.Settings.SiteLimits
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Settings.Frame
  alias MishkaGervaz.Toast

  @impl true
  def mount(socket) do
    {:ok, assign(socket, round: 0, dirty?: false, theirs?: false, rows: nil)}
  end

  @impl true
  def update(%{heard: message}, socket), do: {:ok, heard(socket, message)}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :record, :context]))
      |> read()

    {:ok, new_socket}
  end

  defp read(%{assigns: %{rows: nil}} = socket), do: fresh(socket)
  defp read(socket), do: socket

  defp fresh(socket) do
    site_id = socket.assigns.context[:site_id]
    rows = SiteLimits.rows(site_id)
    assign(socket, rows: rows, values: SiteLimits.values(rows, site_id))
  end

  defp again(socket) do
    socket
    |> fresh()
    |> assign(round: socket.assigns.round + 1, dirty?: false, theirs?: false)
  end

  defp heard(socket, {:form_dirty, _form, dirty?}), do: assign(socket, :dirty?, dirty?)

  defp heard(socket, {:form_saved, _mode, %LimitsForm{}}) do
    Toast.send_toast(:ok, saved_text(socket.assigns.context[:site_id]))
    again(socket)
  end

  defp heard(socket, {:settings_changed, _key}) do
    case socket.assigns.dirty? do
      true -> assign(socket, :theirs?, true)
      false -> again(socket)
    end
  end

  defp heard(socket, :back_to_defaults), do: again(socket)
  defp heard(socket, _message), do: socket

  @impl true
  def handle_event("discard", _params, %{assigns: %{dirty?: true}} = socket) do
    Toast.send_toast(:info, gettext("Your changes were discarded."))
    {:noreply, again(socket)}
  end

  def handle_event("discard", _params, socket) do
    Toast.send_toast(:info, gettext("There is nothing to discard."))
    {:noreply, socket}
  end

  def handle_event("nothing_changed", _params, socket) do
    Toast.send_toast(:info, gettext("Nothing changed."))
    {:noreply, socket}
  end

  def handle_event("defaults", _params, socket) do
    %{context: context, rows: rows, id: id} = socket.assigns

    confirm = [
      title: gettext("Put every limit back to its default?"),
      body: defaults_text(context.site_id, length(rows)),
      tone: :warn,
      confirm_label: gettext("Use the defaults"),
      cancel_label: gettext("Cancel")
    ]

    back = fn page_socket ->
      case SiteLimits.reset(context.actor, context.site_id, rows) do
        :ok ->
          send_update(__MODULE__, id: id, heard: :back_to_defaults)
          Toast.push(page_socket, :ok, gettext("The limits are back to their defaults."))

        {:error, _refused} ->
          Toast.push(page_socket, :error, gettext("You may not change these limits."))
      end
    end

    send(self(), {:settings_ask, confirm, back})
    {:noreply, socket}
  end

  defp saved_text(nil),
    do:
      gettext(
        "The limits are saved for every site that has not set its own. They apply from now on."
      )

  defp saved_text(_site_id), do: gettext("The limits are saved. They apply from now on.")

  defp defaults_text(nil, count),
    do:
      gettext(
        "All %{count} limits go back to the values Automation ships with. A run that is going keeps the time limit it started with.",
        count: count
      )

  defp defaults_text(_site_id, count),
    do:
      gettext(
        "All %{count} limits of this site go back to every site's limits. A run that is going keeps the time limit it started with.",
        count: count
      )

  defp form_id(assigns), do: "site-limits-#{assigns.round}"

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :form_id, form_id(assigns))

    ~H"""
    <div id={@id}>
      <Frame.part
        title={gettext("Limits")}
        sub={gettext("Hard stops the engine keeps, whatever a workflow or a prompt says.")}
        testid="settings-limits"
      >
        <:tools>
          <span
            :if={@dirty?}
            class="mk-in inline-flex items-center whitespace-nowrap rounded-[20px] bg-[#fdf3dc] px-[11px] py-1 text-[10.5px] font-bold text-[#8a5a00]"
            data-testid="settings-limits-dirty"
          >
            {gettext("Changes not saved")}
          </span>
          <Components.action_button
            variant={:secondary}
            phx-click="defaults"
            phx-target={@myself}
            data-testid="settings-limits-defaults"
          >
            {gettext("Back to the defaults")}
          </Components.action_button>
        </:tools>

        <div :if={@theirs?} class="mt-3.5">
          <Components.banner tone={:info} icon="info" testid="settings-limits-theirs">
            {gettext(
              "Someone else saved these limits a moment ago. Discard your changes to see theirs."
            )}
          </Components.banner>
        </div>

        <p
          :if={is_nil(@context[:site_id])}
          class="mt-3.5 mb-0 text-[12.5px] font-medium text-[#6f6d68]"
          data-testid="settings-limits-every-site"
        >
          {gettext("These are every site's limits. A site that sets its own keeps its own.")}
        </p>

        <div class="mt-3.5">
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={LimitsForm}
            current_user={@context.actor}
            submit={:external}
            notify_dirty
            defaults={%{rows: @rows, limits: @values}}
          />
        </div>

        <div class="mt-[18px] flex flex-wrap items-center gap-2.5">
          <span class="min-w-0 flex-[1_1_320px] text-[11.5px] font-medium text-[#6f6d68]">
            {gettext(
              "A lower limit takes effect at once, also for runs that are going. A workflow may set a stricter value for itself, never a looser one."
            )}
          </span>
          <span class="flex flex-none gap-2">
            <Components.action_button
              variant={:secondary}
              phx-click="discard"
              phx-target={@myself}
              class="h-10 whitespace-nowrap"
              data-testid="settings-limits-discard"
            >
              {gettext("Discard")}
            </Components.action_button>
            <Components.action_button
              :if={@dirty?}
              variant={:primary}
              type="submit"
              form={@form_id <> "-form"}
              class="whitespace-nowrap"
              data-testid="settings-limits-save"
            >
              {gettext("Save the limits")}
            </Components.action_button>
            <Components.action_button
              :if={!@dirty?}
              variant={:primary}
              phx-click="nothing_changed"
              phx-target={@myself}
              class="whitespace-nowrap"
              data-testid="settings-limits-save"
            >
              {gettext("Save the limits")}
            </Components.action_button>
          </span>
        </div>
      </Frame.part>
    </div>
    """
  end
end
