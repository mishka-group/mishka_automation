# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AgentAccessPage do
  @moduledoc """
  Opens the "Agent access" block (`automation-agent-access`, #176) the way the CMS's runtime page
  draws it: a LiveView with the site's compiled component on it, handed the signed-in person as
  `current_user`, with the plugins the runtime's mount runs (`RuntimeLive.OnMount.AfterCompile`,
  so `MishkaAutomation.Hooks.AgentAccessLive` follows the person's changes). The site gets
  Automation's kit and page first (`MishkaAutomation.Provision.manifest/0`, as the system, which
  writes only what is missing, `MishkaCmsCore.Runtime.ExtensionProvision.ensure!/4`). Drive it with `Phoenix.LiveViewTest`, finding parts by their
  `data-agent-access`:

      {:ok, view, _html} = AgentAccessPage.open(member, site)
      html = render_async(view)
      view |> form("[data-agent-access=new] form", key: %{name: "laptop"}) |> render_submit()

  An extension that adds a group open to site users opens the page the same way to check its
  group is offered. `site` is the page's site; a master opens it on any site.

  It does NOT prove the page the installer writes: `MishkaAutomation.ProvisionTest` reads that
  back. It draws the same component with the same attributes.
  """

  import Phoenix.LiveViewTest, only: [live_isolated: 3]

  @endpoint Application.compile_env!(:mishka_cms_core, :endpoint)

  defmodule Host do
    @moduledoc false
    use Phoenix.LiveView

    alias MishkaCmsCore.Accounts.User
    alias MishkaCmsCore.Runtime.LiveViewHelpers

    def mount(_params, session, socket) do
      :ok = MishkaCmsCore.Runtime.Translations.put_site(session["site_id"])

      user =
        case session["user_id"] do
          nil -> nil
          id -> Ash.get!(User, id, load: [:permissions, :permission_values], authorize?: false)
        end

      socket = assign(socket, site: session["site"], current_user: user)
      {:ok, MishkaInstaller.Event.Hook.call("RuntimeLive.OnMount.AfterCompile", socket)}
    end

    def render(assigns) do
      ~H"""
      <LiveViewHelpers.component
        component_name="automation-agent-access"
        site={@site}
        id="agent-access"
        current_user={@current_user}
      />
      """
    end
  end

  @doc "Opens the block for `person` (nil for a visitor) on `site`; `{:ok, view, html}`."
  @spec open(map() | nil, map()) :: {:ok, term(), String.t()}
  def open(person, %{id: site_id, name: site_name}) do
    %{} =
      MishkaCmsCore.Runtime.ExtensionProvision.ensure!(
        MishkaAutomation.Provision.manifest(),
        site_id
      )

    session = %{"site" => site_name, "site_id" => site_id, "user_id" => person && person.id}

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_private(:phoenix_endpoint, @endpoint)
    |> Plug.Test.init_test_session(%{})
    |> live_isolated(Host, session: session)
  end
end
