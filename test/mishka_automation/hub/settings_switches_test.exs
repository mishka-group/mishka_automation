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

  alias MishkaAutomation.Settings.{Installed, Pipeline, StandIns, Switch}

  @moduletag :capture_log

  setup do
    people = people!(["admin:dashboard:automation:*"])

    Map.put(
      people,
      :outsider,
      create_user_with_permissions!(["admin:dashboard:automation:workflow"],
        site_id: people.site.id
      )
    )
  end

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

    assert "openai" in StandIns.providers_off(ctx.other.id)
    refute "openai" in StandIns.providers_off(ctx.site.id)
  end

  test "a provider and a model switch for the site; an id the page does not list is refused",
       ctx do
    hub = hub(ctx.admin, ctx.site)
    model = %{"input" => %{"provider" => "openai", "model" => "openai-small", "on" => false}}

    assert {:asked, %{call: _call}} = call_tool(hub, tool("model"), model)
    hub |> approved(tool("model"), model) |> assert_allowed()
    assert "openai-small" in StandIns.models_off(ctx.site.id)

    hub
    |> approved(tool("provider"), %{"input" => %{"provider" => "openai", "on" => false}})
    |> assert_allowed()

    assert "openai" in StandIns.providers_off(ctx.site.id)

    assert {:failed, "provider: takes one of anthropic, openai" <> _} =
             approved(hub, tool("provider"), %{"input" => %{"provider" => "nope", "on" => false}})

    assert {:failed, "model: takes a model of the provider: openai" <> _} =
             approved(hub, tool("model"), %{
               "input" => %{"provider" => "openai", "model" => "nope", "on" => false}
             })

    refute "nope" in StandIns.providers_off(ctx.site.id)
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
