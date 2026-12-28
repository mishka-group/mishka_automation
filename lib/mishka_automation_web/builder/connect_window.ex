# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ConnectWindow do
  @moduledoc """
  "Connect it", the window the Audit's fix of `no_connection` opens
  (`MishkaAutomationWeb.Builder.Audit.fix/5`): the connection form of the site, as step 2 of a
  template's setup opens it, with the name the step asks for and the kind it signs in with
  (`MishkaAutomation.Connection.Missing.wanted/2`). It is tried before it is saved. A draft that lacks
  more than one offers them all, that of the pressed finding chosen (`start_with/1`). A master makes it on
  the workflow's site.

  Its save reaches `MishkaAutomationWeb.Builder.Document.overlay/3`, which closes the window and reads
  the Audit again.
  """
  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Connection
  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomationWeb.Builder.{Document, Parts, Preview}
  alias MishkaAutomationWeb.Builder.FormWindow.Frame
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions
  alias MishkaCmsCoreWeb.Live.Admin.Windows
  alias Phoenix.LiveView.JS

  @settings ["admin:dashboard:automation:settings", "admin:api:automation:settings"]

  @doc "Whether `actor` may add a connection: a master, or who may change the site's settings."
  @spec may?(map() | nil) :: boolean()
  def may?(nil), do: false
  def may?(actor), do: AccessPermissions.match?(actor, %{}, permissions: @settings)

  # The id the builder draws a kind's window under (`MishkaCmsBuilderWeb.Live.KindChrome`).
  @body "pb-kind-window-body"

  @doc """
  Chooses the connection the step `step` names in the window the page opens next: the message comes
  once the window is drawn. A fix's answer has no place to say it.
  """
  @spec start_with(String.t()) :: :ok
  def start_with(step), do: send_update(__MODULE__, id: @body, step: step)

  # What is missing is read once, as the window opens.
  @impl true
  def update(%{step: step}, %{assigns: %{wanted: wanted, chosen: first}} = socket),
    do: {:ok, assign(socket, :chosen, Enum.find(wanted, first, &(step in &1.steps)))}

  def update(%{choose: name}, %{assigns: %{wanted: wanted, chosen: first}} = socket),
    do: {:ok, assign(socket, :chosen, Enum.find(wanted, first, &(&1.name == name)))}

  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(assigns)
      |> assign_new(:site_id, fn -> Preview.site_id(assigns.session) end)
      |> assign_new(:wanted, fn %{site_id: site_id} ->
        assigns.session.document |> Document.to_draft() |> Missing.wanted(site_id)
      end)
      |> assign_new(:chosen, fn %{wanted: wanted} -> List.first(wanted) end)

    {:ok, new_socket}
  end

  @impl true
  def handle_event("choose", %{"name" => name}, socket) do
    %{id: window} = socket.assigns

    asked =
      Windows.before_loss(socket, gettext("What you typed here is lost."), fn page ->
        send_update(__MODULE__, id: window, choose: name)
        page
      end)

    {:noreply, asked}
  end

  # Somebody made it meanwhile: nothing to send, so no button.
  @impl true
  def render(%{chosen: nil} = assigns) do
    ~H"""
    <div data-testid="builder-connect">
      <Frame.frame
        id={"#{@id}-frame"}
        icon="plug"
        title={gettext("Every connection is there")}
        sub={gettext("No step of this draft names one the site does not have.")}
        form_id={"#{@id}-connect"}
        button={@chosen}
      >
        <div id={"#{@id}-connect-form"}></div>
      </Frame.frame>
    </div>
    """
  end

  def render(assigns) do
    assigns =
      assign(assigns,
        form_id: "#{assigns.id}-connect-#{:erlang.phash2(assigns.chosen.name)}",
        actor: on_site(assigns.current_user, assigns.site_id)
      )

    ~H"""
    <div data-testid="builder-connect" data-name={@chosen.name}>
      <Frame.frame
        id={"#{@id}-frame"}
        icon="plug"
        title={gettext("Connect {$name}", name: @chosen.name)}
        sub={gettext("The secret is sealed when you save it and is never shown again.")}
        form_id={@form_id}
        button={gettext("Connect")}
        note={gettext("It is one of this site's connections, for every workflow that may use it.")}
      >
        <div
          :if={match?([_one, _more | _rest], @wanted)}
          class="mb-3 flex flex-wrap items-center gap-1.5"
          role="group"
          aria-label={gettext("Which one?")}
          data-testid="builder-connect-names"
        >
          <button
            :for={%{name: name} <- @wanted}
            type="button"
            phx-click={"#{@id}-frame" |> Windows.send_typing() |> JS.push("choose", target: @myself)}
            phx-value-name={name}
            aria-pressed={to_string(name == @chosen.name)}
            class="h-8 rounded-[10px] border border-(--pb-border) bg-(--pb-float) px-3 text-[12.5px] font-bold text-(--pb-text-2) hover:bg-(--pb-subtle) aria-pressed:border-(--pb-focus) aria-pressed:text-(--pb-focus)"
          >
            {name}
          </button>
        </div>
        <Parts.form_ground>
          <.live_component
            module={MishkaGervaz.Form.Web.Live}
            id={@form_id}
            resource={Connection}
            current_user={@actor}
            submit={:external}
            notify_dirty
            defaults={defaults(@chosen)}
          />
        </Parts.form_ground>
      </Frame.frame>
    </div>
    """
  end

  defp defaults(%{name: name, kind: nil}), do: %{name: name, check: true}
  defp defaults(%{name: name, kind: kind}), do: %{name: name, kind: kind, check: true}

  # A master acts on the workflow's site, so the form asks for no site.
  defp on_site(user, site_id) when is_binary(site_id) do
    if AdminSite.master?(user), do: AdminSite.acting(user, site_id), else: user
  end

  defp on_site(user, _no_site), do: user
end
