# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TestApi do
  @moduledoc "Automation's JSON:API routes, as the host mounts them once it names the domain."
  use AshJsonApi.Router, domains: [MishkaAutomation]
end

defmodule MishkaAutomation.TestRouter do
  @moduledoc """
  The routes this extension's suite drives, mirroring the CMS's admin and public scopes: the site
  of the request's host, the signed-in user, and the CMS's entry gate (anything under
  `admin:dashboard`) before each page's own gate. Dropping any of them changes what a page does, so
  the suite tests the tenancy and permissions a real host enforces.
  """

  use Phoenix.Router

  # `extension_routes/1` expands to `live/3`.
  import Phoenix.LiveView.Router
  use AshAuthentication.Phoenix.Router

  import MishkaCmsCore.ExtensionRouter
  import MishkaCmsCore.Runtime.Plugs.ApiTenantLookupPlug, only: [confirm_bearer_tenant: 2]
  import MishkaCmsCore.Runtime.Plugs.SiteLookupPlug, only: [confirm_tenant: 2]

  # `extension_routes/1` reads the routes through a module name it builds from the config, which
  # Mix does not track: naming its file here makes a route added there recompile this router.
  @external_resource Path.expand("../../lib/mishka_automation_web/routes.ex", __DIR__)

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:fetch_live_flash)
    plug(:put_root_layout, html: {MishkaAutomation.TestLayouts, :root})
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers)
    plug(MishkaCmsCore.Runtime.Plugs.SiteLookupPlug)
    plug(:load_from_session)
    plug(:confirm_tenant)
    plug(:set_actor, :user)
  end

  scope "/admin/dashboard" do
    pipe_through([:browser])

    ash_authentication_live_session :test_authenticated_routes,
      on_mount: [
        {MishkaCmsCore.LiveUserAuth, :live_user_required},
        {MishkaCmsCore.LiveUserAuth, {:require_permission, [{:under, "admin:dashboard"}]}}
      ] do
      extension_routes(:admin)
    end

    # The workflow builder is an editor, which the CMS routes in a live session of its own.
    ash_authentication_live_session :test_authenticated_standalone_routes,
      on_mount: [
        {MishkaCmsCore.LiveUserAuth, :live_user_required},
        {MishkaCmsCore.LiveUserAuth, {:require_permission, [{:under, "admin:dashboard"}]}}
      ] do
      extension_routes(:admin_standalone)
    end
  end

  # The host's `:extension_api` pipeline, without its install and maintenance gates: the site of the
  # request's host, no CSRF and no sign-in (a webhook proves itself).
  pipeline :extension_api do
    plug(:fetch_session)
    plug(MishkaCmsCore.Runtime.Plugs.SiteLookupPlug)
  end

  # The host's `:api` pipeline, without its CORS, rate and availability gates.
  pipeline :api do
    plug(:accepts, ["json"])
    plug(MishkaCmsCore.Runtime.Plugs.ApiTenantLookupPlug)
    plug(:load_from_bearer)
    plug(:confirm_bearer_tenant)
    plug(:set_actor, :user)
    plug(MishkaCmsCore.Runtime.Plugs.AdminSurfacePlug, surface: :api)
  end

  scope "/api/json" do
    pipe_through([:api])
    forward("/", MishkaAutomation.TestApi)
  end

  scope "/" do
    pipe_through([:extension_api])
    extension_routes(:api)
  end

  # The host's page scope: the site of the request's host and the person signed in there.
  scope "/" do
    pipe_through([:browser])
    extension_routes(:public)
  end
end
