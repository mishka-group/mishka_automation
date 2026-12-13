# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Hub.AgentAccessCard do
  @moduledoc """
  The MCP hub page's "Agent access page" strip (`automation.hub.agent_access`): whether the site
  has the page where its signed-in people make their own keys and see their agents' calls
  (`MishkaAutomation.Provision.agent_access_path/1`, one read after the page opens).

    * The site has it: "Open", to the page wherever the owner moved it.
    * It has none (a site set up before the page shipped): "Set it up", for whoever may write the
      site's pages (`MishkaCmsCore.Runtime.ExtensionProvision.allowed?/2`, asked again on the
      press), which runs `MishkaAutomation.Provision.install/2` and writes only what is missing;
      anyone else is told who can. The Overview's Doctor does the same for the whole extension.
    * A master on All sites is asked to pick a site.

  ## Test ids

  `hub-agent-access` (`data-state`: `no-site`, `reading`, `missing`, `ready`, `failed`),
  `hub-agent-access-open`, `hub-agent-access-set-up`, `hub-agent-access-not-allowed`,
  `hub-agent-access-error`.
  """

  use Phoenix.LiveComponent
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Provision
  alias MishkaCmsCore.Runtime.ExtensionProvision

  @impl true
  def mount(socket), do: {:ok, assign(socket, error: nil)}

  @impl true
  def update(assigns, socket) do
    new_socket =
      socket
      |> assign(Map.take(assigns, [:id, :part, :context]))
      |> read_once()

    {:ok, new_socket}
  end

  defp read_once(%{assigns: %{path: _read}} = socket), do: socket

  defp read_once(%{assigns: %{context: %{site_id: site_id}}} = socket) when is_binary(site_id) do
    MishkaGervaz.Messages.assign_async(socket, :path, fn ->
      {:ok, %{path: Provision.agent_access_path(site_id)}}
    end)
  end

  defp read_once(socket), do: assign(socket, :path, nil)

  @impl true
  def handle_event("set_up", _params, %{assigns: %{context: context}} = socket) do
    new_socket =
      case {allowed?(context.actor), context.site_id} do
        {true, site_id} when is_binary(site_id) -> set_up(socket, site_id, context.actor)
        _refused -> assign(socket, :error, gettext("You may not set this page up."))
      end

    {:noreply, new_socket}
  end

  defp set_up(socket, site_id, actor) do
    case Provision.install(site_id, actor) do
      %{error: message} ->
        assign(socket, :error, message)

      _report ->
        path = Provision.agent_access_path(site_id)
        assign(socket, path: Phoenix.LiveView.AsyncResult.ok(path), error: nil)
    end
  end

  defp allowed?(actor), do: ExtensionProvision.allowed?(Provision.manifest(), actor)

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        state: state(assigns.path),
        allowed?: allowed?(assigns.context[:actor])
      )

    ~H"""
    <section
      class="flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-[#ecebe6] bg-white px-[18px] py-3.5 shadow-[0_1px_2px_rgba(30,28,24,0.04)]"
      data-testid="hub-agent-access"
      data-state={@state}
    >
      <div class="min-w-0">
        <div class="text-[13.5px] font-extrabold text-[#17161a]">{gettext("Agent access page")}</div>
        <div class="mt-0.5 text-[12px] font-medium text-[#6f6d68]">{explain(@state)}</div>
        <div
          :if={@error}
          class="mt-1 text-[12px] font-semibold text-[#b4233c]"
          data-testid="hub-agent-access-error"
        >
          {@error}
        </div>
      </div>
      <a
        :if={@state == "ready"}
        href={@path.result}
        class="mk-btn inline-flex h-9 items-center rounded-lg border border-[#e4e2dc] bg-white px-3 text-[12.5px] font-bold text-[#17161a] no-underline"
        data-testid="hub-agent-access-open"
      >
        {gettext("Open")}
      </a>
      <button
        :if={@state == "missing" and @allowed?}
        type="button"
        phx-click="set_up"
        phx-target={@myself}
        class="mk-btn inline-flex h-9 cursor-pointer items-center rounded-lg bg-[#17161a] px-3 text-[12.5px] font-bold text-white"
        data-testid="hub-agent-access-set-up"
      >
        {gettext("Set it up")}
      </button>
      <span
        :if={@state == "missing" and !@allowed?}
        class="text-[12px] font-medium text-[#6f6d68]"
        data-testid="hub-agent-access-not-allowed"
      >
        {gettext("An admin who may write this site's pages can set it up.")}
      </span>
    </section>
    """
  end

  defp state(nil), do: "no-site"
  defp state(%{failed: failed}) when not is_nil(failed), do: "failed"
  defp state(%{ok?: true, result: path}) when is_binary(path), do: "ready"
  defp state(%{ok?: true}), do: "missing"
  defp state(_reading), do: "reading"

  defp explain("no-site"), do: gettext("Pick a site to see its Agent access page.")

  defp explain("ready"),
    do:
      gettext(
        "Signed-in people of this site make their own agent keys there and see what their agents call."
      )

  defp explain("missing"),
    do:
      gettext(
        "This site has no Agent access page yet, so its people cannot make their own agent keys."
      )

  defp explain("failed"), do: gettext("The page could not be looked up. Open the hub again.")
  defp explain("reading"), do: gettext("Looking for the page…")
end
