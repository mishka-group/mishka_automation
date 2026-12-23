# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ApiOrigin do
  @moduledoc """
  A call a run makes to its own site's API keeps the run's chain (#147), on the core's
  `"api:request:after_tenant_resolve"`, which every JSON:API and GraphQL request fires once its
  site is known (`MishkaCmsCore.Runtime.Plugs.ApiTenantLookupPlug`).

  A "Call a web address" step signs its run's origin into the `x-mishka-origin` header of a call to
  its site's own address. When it checks out for the request's site
  (`MishkaAutomation.Engine.Origin.verify/2`), it goes into the shared Ash context of the request,
  as a step that writes through Ash puts it there itself (`Origin.opts/2`): AshJsonApi and
  AshGraphql hand that context to every action, so the CMS event the change fires names the run,
  and the loop guard counts the workflow it starts as the next in the chain.

  A request with no such header, or a forged, old or other site's one, is left as it came: a header
  can only make a chain longer, never shorter. No query, and one read of a header for a request a
  run did not make.
  """
  use MishkaInstaller.Event.Hook,
    event: "api:request:after_tenant_resolve",
    initial: %{priority: 50}

  alias Ash.PlugHelpers
  alias MishkaAutomation.Engine.Origin

  @impl true
  def call(%Plug.Conn{halted: false, assigns: %{current_site: %{id: site_id}}} = conn) do
    with [token | _more] <- Plug.Conn.get_req_header(conn, Origin.header()),
         %{} = origin <- Origin.verify(token, site_id) do
      {:reply, PlugHelpers.update_context(conn, &Origin.put(&1, origin))}
    else
      _a_person_or_another_program -> {:reply, conn}
    end
  end

  def call(conn), do: {:reply, conn}
end
