# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.TakeOffWindow do
  @moduledoc """
  The window "Take off" opens for a person on an MCP's list, on the MCP's page and on theirs: what
  follows, and with a live key of theirs on it the tick that revokes it too
  (`MishkaAutomation.Hub.Page.TakeOffForm`). The page that draws it answers the form's
  `{:form_saved, :create, %TakeOffForm{}}` with `saved/1`, a toast whose Undo sends
  `{:toast_undo, {:hub_mcp_person_back, back}}`, and `{:form_cancelled, TakeOffForm}` by closing it.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Hub.Page.TakeOffForm
  alias MishkaAutomation.{HubClient, HubMcpPerson}
  alias MishkaAutomationWeb.{Components, UIAdapter}
  alias MishkaAutomationWeb.Hub.Actions
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @id "hub-take-off-window"

  @doc "The window's id."
  @spec id() :: String.t()
  def id, do: @id

  @doc """
  What the window opens with for the list row `id`: the row with its MCP, read as `reader` so their
  policies decide, and how many live keys and sign-ins its person has on it. Two queries.
  """
  @spec open(map(), String.t()) :: {:ok, %{listed: HubMcpPerson.t(), keys: integer()}} | :error
  def open(reader, id) do
    case Actions.read_listed(reader, id) do
      {:ok, %HubMcpPerson{} = listed} -> {:ok, %{listed: listed, keys: keys(listed)}}
      _not_here -> :error
    end
  end

  defp keys(%{mcp: mcp, user_id: user_id, site_id: site_id}) do
    HubClient
    |> Ash.Query.filter(group == ^mcp.key and user_id == ^user_id and is_nil(revoked_at))
    |> Ash.count!(tenant: site_id, authorize?: false)
  end

  @doc "What the page says once they are off the list, and what its Undo sends."
  @spec saved(TakeOffForm.t()) :: {String.t(), keyword()}
  def saved(%{back: back, revoked: revoked}),
    do: {said(revoked), [undo: {:hub_mcp_person_back, back}]}

  defp said(0), do: gettext("Taken off the list. Their key on it stops on its next call.")

  defp said(revoked) do
    gettext(
      ".input {$count :number}\n.match $count\none {{Taken off the list, and their key on it is revoked. Undo brings back the place on the list, not the key.}}\n* {{Taken off the list, and their {$count} keys on it are revoked. Undo brings back the place on the list, not the keys.}}",
      count: revoked
    )
  end

  attr(:taking_off, :map, required: true, doc: "The answer of `open/2`.")
  attr(:round, :integer, required: true)
  attr(:reader, :map, required: true)

  def window(assigns) do
    %{listed: listed, keys: keys} = assigns.taking_off

    assigns =
      assigns
      |> assign(:id, @id)
      |> assign(:form_id, "hub-take-off-form-#{assigns.round}")
      |> assign(:resource, TakeOffForm)
      |> assign(:name, listed.mcp.name)
      |> assign(:defaults, %{listed_id: listed.id, keys: keys, revoke: false})

    ~H"""
    <UIAdapter.window
      id={@id}
      icon="user"
      title={gettext("Take them off \"{$name}\"?", name: @name)}
      sub={
        gettext(
          "Their key on it stops on its next call, and their agents there sign in again to use it. Undo puts them back."
        )
      }
      request_close={Windows.ask_close(@id)}
    >
      <.live_component
        module={MishkaGervaz.Form.Web.Live}
        id={@form_id}
        resource={@resource}
        current_user={@reader}
        submit={:external}
        defaults={@defaults}
        notify_dirty
      />
      <:footer>
        <span class="flex-auto"></span>
        <Components.action_button phx-click={Windows.ask_close(@id)}>
          {gettext("Cancel")}
        </Components.action_button>
        <Components.action_button
          variant={:primary}
          type="submit"
          form={@form_id <> "-form"}
          data-testid="hub-take-off-save"
        >
          {gettext("Take off")}
        </Components.action_button>
      </:footer>
    </UIAdapter.window>
    """
  end
end
