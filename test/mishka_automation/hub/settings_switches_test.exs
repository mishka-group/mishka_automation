# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.SettingsSwitchesTest do
  @moduledoc """
  The Settings page's switches through the hub (#225, `MishkaAutomation.Settings.Switches`): a
  site admin's agent reads and turns its own site's, never another's; a master's agent turns the
  site it names; each switch asks first, as the page asks; a staff member without the settings
  area finds none of them.
  """
  # The settings cache and the hub's plugins are the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.Settings.{Installed, Pipeline, Providers, Switch}

  @moduletag :capture_log

  setup do
    people = people!(["admin:dashboard:automation:*"])

    for {site, admin} <- [{people.site, people.admin}, {people.other, people.stranger}],
        kind <- ~w(anthropic openai) do
      model_provider!(kind, (kind == "openai" && ~w(gpt-5.5)) || ~w(claude-opus-5-5),
        actor: admin,
        tenant: site.id
      )
    end

    Map.put(
      people,
      :outsider,
      create_user_with_permissions!(["admin:dashboard:automation:workflow"],
        site_id: people.site.id
      )
    )
  end

  defp off?(site, slug), do: Providers.find(site.id, slug).off?

  defp model_off?(site, slug, id),
    do: Enum.find(Providers.find(site.id, slug).models, &(&1.id == id)).off?

  defp hub(user, site), do: caller(user, site.id, group: "dev", read_only: false)

  defp approved(caller, name, args),
    do: MishkaAutomation.Hub.Call.run(caller, name, args, asked: true)

  defp tool(name), do: "automation:settings_switches:" <> name

  test "a site admin's agent reads its site's switches with no ask", ctx do
    state = ctx.admin |> hub(ctx.site) |> call_tool(tool("state")) |> assert_allowed()

    assert %{"automation" => %{"on" => true}, "plugins" => [_ | _], "providers" => [_ | _]} =
             state

    assert %{"before" => [%{"key" => "automation.act_as", "engine" => true} | _]} =
             state["pipeline"]
  end

  test "Automation on and off asks first, needs a reason, and stays on the admin's site", ctx do
    hub = hub(ctx.admin, ctx.site)
    off = %{"input" => %{"on" => false, "reason" => "Moving servers"}}

    assert {:asked, %{call: _call}} = call_tool(hub, tool("automation"), off)
    assert Switch.on?(ctx.site.id)

    assert {:failed, "reason: is needed" <> _} =
             approved(hub, tool("automation"), %{"input" => %{"on" => false}})

    assert Switch.on?(ctx.site.id)

    assert %{"on" => false, "why" => %{"reason" => "Moving servers"}} =
             hub |> approved(tool("automation"), off) |> assert_allowed()

    refute Switch.on?(ctx.site.id)
    assert Switch.on?(ctx.other.id)

    assert_site_refused(approved(hub, tool("automation"), on_site(off, ctx.other)))

    hub |> approved(tool("automation"), %{"input" => %{"on" => true}}) |> assert_allowed()
    assert Switch.on?(ctx.site.id)
  end

  test "a master's agent switches the site it names, as that site's admin", ctx do
    hub = hub(ctx.master, ctx.site)

    hub
    |> approved(
      tool("automation"),
      on_site(%{"input" => %{"on" => false, "reason" => "Pause"}}, ctx.other)
    )
    |> assert_allowed()

    refute Switch.on?(ctx.other.id)
    assert Switch.on?(ctx.site.id)

    hub
    |> approved(
      tool("provider"),
      on_site(%{"input" => %{"provider" => "openai", "on" => false}}, ctx.other)
    )
    |> assert_allowed()

    assert off?(ctx.other, "openai")
    refute off?(ctx.site, "openai")
  end

  test "a provider and a model switch for the site; an id the page does not list is refused",
       ctx do
    hub = hub(ctx.admin, ctx.site)
    model = %{"input" => %{"provider" => "openai", "model" => "gpt-5.5", "on" => false}}

    assert {:asked, %{call: _call}} = call_tool(hub, tool("model"), model)
    hub |> approved(tool("model"), model) |> assert_allowed()
    assert model_off?(ctx.site, "openai", "gpt-5.5")
    refute model_off?(ctx.other, "openai", "gpt-5.5")

    hub
    |> approved(tool("provider"), %{"input" => %{"provider" => "openai", "on" => false}})
    |> assert_allowed()

    assert off?(ctx.site, "openai")

    assert {:failed, "provider: takes one of anthropic, openai" <> _} =
             approved(hub, tool("provider"), %{"input" => %{"provider" => "nope", "on" => false}})

    assert {:failed, "model: takes a model of the provider: gpt-5.5"} =
             approved(hub, tool("model"), %{
               "input" => %{"provider" => "openai", "model" => "nope", "on" => false}
             })
  end

  test "a plugin workflows use is switched off with a reason, which the state gives", ctx do
    hub = hub(ctx.admin, ctx.site)
    off = %{"plugin" => Installed.budget(), "on" => false}
    project = create_project!(actor: ctx.admin, tenant: ctx.site.id)
    create_workflow!(%{project_id: project.id}, actor: ctx.admin, tenant: ctx.site.id)

    assert {:failed, "reason: is needed: workflows use this plugin"} =
             approved(hub, tool("plugin"), %{"input" => off})

    assert Installed.budget_on?(ctx.site.id)

    hub
    |> approved(tool("plugin"), %{"input" => Map.put(off, "reason", "A flat plan now")})
    |> assert_allowed()

    refute Installed.budget_on?(ctx.site.id)
    assert %{"plugins" => plugins} = hub |> call_tool(tool("state")) |> assert_allowed()

    assert %{"why" => %{"reason" => "A flat plan now"}} =
             Enum.find(plugins, &(&1["id"] == Installed.budget()))
  end

  test "Automation's own plugin is always on, by the agent as on the page", ctx do
    assert {:failed, "plugin: takes an installed plugin" <> _} =
             ctx.admin
             |> hub(ctx.site)
             |> approved(tool("plugin"), %{
               "input" => %{"plugin" => Installed.core(), "on" => false}
             })

    assert Installed.off(ctx.site.id) == MapSet.new()
  end

  test "the pipeline keeps the order the agent sends, the engine's hooks on and Permission and site first",
       ctx do
    hub = hub(ctx.admin, ctx.site)
    keys = for hook <- Pipeline.hooks(ctx.site.id).before, do: hook.key
    [pinned | rest] = keys
    sent = for key <- Enum.reverse(keys), do: %{"key" => key}

    assert {:asked, %{call: _call}} =
             call_tool(hub, tool("pipeline"), %{"input" => %{"hooks" => %{"before" => sent}}})

    hub
    |> approved(tool("pipeline"), %{"input" => %{"hooks" => %{"before" => sent}}})
    |> assert_allowed()

    assert [pinned | Enum.reverse(rest)] ==
             for(hook <- Pipeline.hooks(ctx.site.id).before, do: hook.key)

    assert {:failed, "hooks: cannot switch off a hook of the engine"} =
             approved(hub, tool("pipeline"), %{
               "input" => %{"hooks" => %{"before" => [%{"key" => pinned, "on" => false}]}}
             })

    assert {:failed, "hooks: names no hook" <> _} =
             approved(hub, tool("pipeline"), %{
               "input" => %{"hooks" => %{"before" => [%{"key" => "No.Such.Hook"}]}}
             })

    assert Enum.all?(Pipeline.hooks(ctx.other.id).before, & &1.on?)
  end

  test "a staff member without the settings area finds no switch", ctx do
    for name <- ~w(state automation plugin provider model pipeline),
        do:
          assert({:refused, :not_found} = ctx.outsider |> hub(ctx.site) |> call_tool(tool(name)))
  end
end
