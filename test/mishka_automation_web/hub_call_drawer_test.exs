# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubCallDrawerTest do
  @moduledoc """
  A line of the call log opens the same drawer on the hub page, One client and an MCP's Calls tab
  (`MishkaAutomationWeb.Hub.Calls`): a master on All sites opens another site's call with its key,
  person and site; a site admin opens their own with whom it acted as and which key; a call that is
  gone says so, and only that.
  """
  use MishkaAutomation.Test.HubPageCase

  import ExUnit.CaptureLog

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Hub.{Call, Caller}
  alias MishkaAutomation.HubCall
  alias MishkaAutomationWeb.Hub.Calls
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @tool "nothing:here:at_all"

  defp caller(client, user) do
    {:ok, caller} =
      Caller.builder(%{
        user: user,
        site_id: client.site_id,
        client_id: client.id,
        client_name: client.name,
        group: client.group,
        read_only: client.read_only
      })

    caller
  end

  defp call!(key, user) do
    Call.run(caller(key, user), @tool, %{})

    HubCall
    |> Ash.read!(tenant: key.site_id, authorize?: false)
    |> Enum.find(&(&1.client_id == key.id))
  end

  defp open_line(view, call) do
    view |> element("[data-testid=hub-call-row][id$='#{call.id}']") |> render_click()
    view
  end

  # A call's time as the log keeps it: nil for a call refused before it ran.
  defp timed!(call, ms) do
    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_hub_calls SET ms = $1 WHERE id = $2",
      [ms, Ecto.UUID.dump!(call.id)]
    )
  end

  defp drawer, do: "#" <> Calls.id() <> " [data-testid=hub-drawer-call]"

  test "a master on All sites opens a call of another site, with its key, person and site", ctx do
    far = create_site!()
    :ok = Extensions.mark_installed!(far.id, :mishka_automation, "0.0.1")
    far_admin = create_user_with_permissions!(admin_permissions(), site_id: far.id)

    key =
      Generator.generate(Generator.hub_key(name: "far-key", actor: far_admin, tenant: far.id))

    call = call!(key, far_admin)
    :ok = AdminSite.keep(ctx.master, AdminSite.all())

    {:ok, view, _html} = open_hub(ctx.master_conn)
    render_click(view, "hub_call_open", %{"id" => call.id})

    assert has_element?(view, drawer(), @tool)
    assert has_element?(view, "[data-testid=hub-call-key]", "far-key")
    assert has_element?(view, "[data-testid=hub-call-key]", key.prefix)
    assert has_element?(view, "[data-testid=hub-call-site]", far.name)

    assert has_element?(
             view,
             "[data-testid=hub-call-who]",
             MishkaAutomation.People.display(far_admin)
           )

    assert has_element?(view, "[data-testid=hub-call-reason]", call.reason)
    assert has_element?(view, "[data-testid=hub-call-id]", call.id)

    assert view
           |> element("[data-testid=hub-call-key] a")
           |> render() =~ "/automation/hub/clients/#{key.id}"
  end

  test "a site admin opens their own call from the log, with whom it acted as", ctx do
    call = call!(ctx.key, ctx.site_admin)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_line(view, call)

    assert has_element?(view, drawer(), @tool)
    assert has_element?(view, "[data-testid=hub-call-key]", ctx.key.name)
    assert has_element?(view, "[data-testid=hub-call-who]")
    refute has_element?(view, "[data-testid=hub-call-site]")
  end

  test "a call refused before it ran shows no Took row; one that ran says how long it took",
       ctx do
    refused = call!(ctx.key, ctx.site_admin)
    refute refused.outcome == :asked
    timed!(refused, nil)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_line(view, refused)

    assert has_element?(view, drawer(), @tool)
    refute has_element?(view, drawer(), "Took")

    timed!(refused, 42)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_line(view, refused)
    assert unmarked(view |> element("[data-testid=hub-call-took]") |> render()) =~ "42 ms"
  end

  test "a script's line shows the script and each call it made, and a call leads back to it",
       ctx do
    code = ~s|local all = hub.call("#{@tool}", {})\nreturn all|
    %{} = MishkaAutomation.Test.HubLua.lua_eval(caller(ctx.key, ctx.site_admin), code)
    calls = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)
    script = Enum.find(calls, &(&1.tool == "lua_eval"))
    made = Enum.find(calls, &(&1.tool == @tool))

    {:ok, view, _html} = open_hub(ctx.site_admin_conn)
    open_line(view, script)
    assert has_element?(view, "[data-testid=hub-call-script]", "return all")
    refute has_element?(view, "[data-testid=hub-call-of-script]")

    view |> element("[data-testid=hub-call-inner-line]", @tool) |> render_click()
    assert has_element?(view, "[data-testid=hub-call-id]", made.id)
    refute has_element?(view, "[data-testid=hub-call-script]")

    view |> element("[data-testid=hub-call-of-script]") |> render_click()
    assert has_element?(view, "[data-testid=hub-call-id]", script.id)
    assert has_element?(view, "[data-testid=hub-call-script]", "local all")
  end

  test "a line of an MCP's Calls tab and of One client opens the drawer", ctx do
    call = call!(ctx.key, ctx.site_admin)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :mcp, ctx.key.group, tab: "calls")
    view |> open_line(call)
    assert has_element?(view, drawer(), @tool)

    {:ok, view, _html} = open_hub(ctx.site_admin_conn, :client, ctx.key, tab: "calls")
    view |> open_line(call)
    assert has_element?(view, drawer(), @tool)
  end

  test "a call of another site is gone for a site admin, and logs nothing", ctx do
    far = create_site!()
    :ok = Extensions.mark_installed!(far.id, :mishka_automation, "0.0.1")
    far_admin = create_user_with_permissions!(admin_permissions(), site_id: far.id)
    key = Generator.generate(Generator.hub_key(name: "far-key", actor: far_admin, tenant: far.id))
    call = call!(key, far_admin)

    log =
      capture_log(fn ->
        assert Calls.read_one(ctx.site_admin, call.id) == {:error, :gone}
        assert Calls.read_one(ctx.site_admin, "not-an-id") == {:error, :gone}
      end)

    refute log =~ "could not be read"
  end

  defp admin_permissions, do: MishkaAutomation.Test.HubPageCase.admin_permissions()
end
