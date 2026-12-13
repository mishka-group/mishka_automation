# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.KeyWindow do
  @moduledoc """
  The "New access key" window (#67): `MishkaAutomation.HubClient`'s gervaz create form in a
  window, sent from its footer. The hub page opens it empty (`defaults/1`); One client opens it as
  "Let it connect again" for a revoked key (#182), filled from the old key (`from/1`): a revoked
  key is never brought back, so the person gets a fresh one with the same name, person, group,
  read only and calls a minute.

  The page hears `{:form_saved, :create, %HubClient{}}` with the new key's token in its
  `__metadata__`, and `{:form_cancelled, HubClient}`.

  ## Test ids

  `hub-key-window`, `hub-key-save`.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.HubClient
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "hub-key-window"

  @doc "The window's id, for `MishkaCmsCoreWeb.Live.Admin.Windows.open/2` and `close/2`."
  @spec id() :: String.t()
  def id, do: @id

  @doc "An empty key's values on `site_id`, or with a site to pick for a master on All sites."
  @spec defaults(String.t() | nil) :: map()
  def defaults(nil), do: %{group: "read", calls_a_minute: 60, ends_in_days: "90"}
  def defaults(site_id), do: Map.put(defaults(nil), :site_id, site_id)

  @doc "A new key's values taken from the revoked `client`, on its own site."
  @spec from(HubClient.t()) :: map()
  def from(%HubClient{} = client) do
    client.site_id
    |> defaults()
    |> Map.merge(%{
      name: client.name,
      user_id: client.user_id,
      group: client.group,
      read_only: client.read_only,
      calls_a_minute: client.calls_a_minute
    })
  end

  attr(:round, :integer, required: true)
  attr(:user, :map, required: true)
  attr(:defaults, :map, required: true)

  @doc "The window, its form new for every `round`."
  def window(assigns) do
    assigns =
      assigns
      |> assign(:form_id, "hub-key-form-#{assigns.round}")
      |> assign(:resource, HubClient)

    ~H"""
    <UIAdapter.window
      id="hub-key-window"
      icon="key"
      title={gettext("New access key")}
      sub={
        gettext("For a script or CI. It acts as a person, with at most that person's permissions.")
      }
      request_close={Windows.ask_close("hub-key-window")}
      class="sm:w-[min(680px,calc(100vw-48px))]"
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@user}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto text-[11.5px] font-medium text-[#6f6d68]">
          {gettext(
            "The key is shown once, right after this. Only its first letters can be seen later."
          )}
        </span>
        <Components.action_button phx-click={Windows.ask_close("hub-key-window")}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-key-save"
        >
          {gettext("Make the key")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
