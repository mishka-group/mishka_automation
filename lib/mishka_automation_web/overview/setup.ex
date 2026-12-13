# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Overview.Setup do
  @moduledoc """
  Setting Automation up on a site from the Overview, with the core's own installer, as the Blog and
  Document dashboards do (`MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanel`): the
  "Not set up" badge on a site that never was, which opens the installer, whose press runs
  `MishkaAutomation.Provision.install/2`. Automation ships no kit or page, so a set-up site has no
  Doctor or Repair here; its MCP hub keys are made on the hub's own dashboard pages.

  Unlike the Blog, the Overview is not replaced by the installer on a site not set up (Automation's
  pages work there); the badge opens it, and "Not now" closes it.

  Only a person who may set Automation up (`MishkaAutomation.Provision.allowed?/1`) is shown any
  of it, and it is asked again on every press. A site admin sets up their own site; a master picks
  one of the sites the page offered, the one picked in the top bar first
  (`MishkaCmsCore.Accounts.AdminSite`), and a site id the page never offered is refused.

  ## Wiring

      socket = Setup.assign_setup(socket, session)

      def handle_event(event, params, socket) when event in Setup.events(),
        do: {:noreply, Setup.handle(event, params, socket)}

  The template draws `ExtensionInstallerPanel.badge/1` and, when `@showing_installer?`,
  `first_run_screen/1`, with the id `"automation-provision"`.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import Phoenix.Component, only: [assign: 2, assign: 3]

  require Ash.Query

  alias MishkaAutomation.Provision
  alias MishkaCmsCore.Runtime.Site
  alias MishkaCmsCoreWeb.Live.Admin.Components.ExtensionInstallerPanel

  @events ~w(extension_install extension_site extension_open extension_skip)

  @doc "The events `handle/3` answers."
  @spec events() :: [String.t()]
  def events, do: @events

  @doc """
  Puts the installer and who may run it on `socket`: `may_provision?`, `provision_sites` (a
  master's choices, `{name, id}`), `provision_site_id` and `showing_installer?`. One read of the
  sites for a master who may provision; nothing for anyone else.
  """
  @spec assign_setup(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def assign_setup(socket, session) do
    socket
    |> assign_provision(session)
    |> ExtensionInstallerPanel.setup(app: :mishka_automation, noun: gettext("automation"))
    |> then(&ExtensionInstallerPanel.start_on(&1, &1.assigns.provision_site_id))
    |> gate()
  end

  @doc "Answers one of `events/0` on `socket`, see the moduledoc."
  @spec handle(String.t(), map(), Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def handle("extension_install", params, socket) do
    socket
    |> ExtensionInstallerPanel.install(chosen_site(socket, params), allowed?(socket))
    |> gate()
  end

  def handle("extension_site", params, socket),
    do: socket |> ExtensionInstallerPanel.choose(chosen_site(socket, params)) |> gate()

  def handle("extension_open", _params, socket),
    do: socket |> ExtensionInstallerPanel.open() |> gate()

  def handle("extension_skip", _params, socket),
    do: socket |> ExtensionInstallerPanel.close() |> gate()

  def handle(_event, _params, socket), do: socket

  @doc """
  The site a press is about: a site admin's own whatever the form said; for a master, the
  `site_id` of the form when the page offered it, `:refused` when it did not, `:none` when the form
  named none.
  """
  @spec chosen_site(Phoenix.LiveView.Socket.t(), map()) :: String.t() | :none | :refused
  def chosen_site(%{assigns: %{current_user: %{site_id: site_id}}}, _params)
      when is_binary(site_id),
      do: site_id

  def chosen_site(%{assigns: %{provision_sites: sites}}, %{"site_id" => asked})
      when is_binary(asked) and asked != "",
      do: Enum.find_value(sites, :refused, fn {_name, id} -> id == asked && id end)

  def chosen_site(_socket, _params), do: :none

  # Asked again on every press: a hidden button hides nothing from a socket.
  defp allowed?(socket), do: Provision.allowed?(socket.assigns[:current_user])

  defp gate(socket),
    do: assign(socket, :showing_installer?, socket.assigns.extension_install.showing == true)

  defp assign_provision(socket, session) do
    user = socket.assigns[:current_user]
    allowed? = Provision.allowed?(user)

    {sites, chosen} =
      case {allowed?, user} do
        {false, _user} -> {[], nil}
        {true, %{site_id: site_id}} when is_binary(site_id) -> {[], site_id}
        {true, _master} -> offered_sites(socket.assigns[:admin_site], session)
      end

    assign(socket,
      may_provision?: allowed?,
      provision_sites: sites,
      provision_site_id: chosen
    )
  end

  defp offered_sites(picked, session) do
    sites =
      Site
      |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
      |> Ash.Query.filter(active == true)
      |> Ash.Query.sort(name: :asc)
      |> Ash.Query.select([:id, :name])
      |> Ash.read!(authorize?: false)
      |> Enum.map(&{&1.name, &1.id})

    ids = Enum.map(sites, &elem(&1, 1))
    here = Enum.find([picked, host_site(session)], &(&1 in ids))

    {sites, here || List.first(ids)}
  end

  defp host_site(%{"current_site" => %{id: id}}), do: id
  defp host_site(_session), do: nil
end
