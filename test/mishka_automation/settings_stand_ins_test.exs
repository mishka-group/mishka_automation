# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.StandInsTest do
  @moduledoc """
  What the Settings page keeps for the parts whose plugin is still to come: each save is checked,
  kept for one site only, and read back as saved; a refused one keeps nothing.
  """
  # The settings cache is every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Settings.{Sample, StandIns}
  alias MishkaAutomation.Tools

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, other: other, admin: admin}
  end

  test "a job's model, effort and fallback are saved for the site, and a judge that is its own writer is refused",
       ctx do
    [job | _rest] = Sample.jobs()
    other_model = Enum.find(Sample.models(), &(&1 != job.model))

    typed = %{job.id => %{"model" => other_model, "effort" => "3", "fallback" => "stop"}}
    assert {:ok, _jobs} = StandIns.save_jobs(ctx.admin, ctx.site.id, typed)

    saved = Enum.find(StandIns.jobs(ctx.site.id), &(&1.id == job.id))
    assert {saved.model, saved.effort, saved.fallback} == {other_model, 3, "stop"}
    assert Enum.find(StandIns.jobs(ctx.other.id), &(&1.id == job.id)).model == job.model

    assert {:error, message} =
             StandIns.save_jobs(ctx.admin, ctx.site.id, %{job.id => %{"model" => "no-such-model"}})

    assert is_binary(message)
    assert Enum.find(StandIns.jobs(ctx.site.id), &(&1.id == job.id)).model == other_model

    writer = Enum.find(StandIns.jobs(ctx.site.id), &(&1.id == "writing"))

    assert {:error, _sentence} =
             StandIns.save_jobs(ctx.admin, ctx.site.id, %{"judge" => %{"model" => writer.model}})
  end

  test "a provider is turned off and on again for one site", ctx do
    assert {:ok, _off} = StandIns.set_provider(ctx.admin, ctx.site.id, "openai", false)
    assert "openai" in StandIns.providers_off(ctx.site.id)
    refute "openai" in StandIns.providers_off(ctx.other.id)

    assert {:ok, _off} = StandIns.set_provider(ctx.admin, ctx.site.id, "openai", true)
    refute "openai" in StandIns.providers_off(ctx.site.id)
  end

  test "a provider's limits are saved as whole numbers in range, else refused with nothing kept",
       ctx do
    assert {:ok, _kept} =
             StandIns.save_provider_limits(ctx.admin, ctx.site.id, "anthropic", %{
               "rpm" => "300",
               "tpm" => "200000",
               "cap" => "100",
               "at_cap" => "stop",
               "timeout" => "60",
               "retries" => "1"
             })

    assert StandIns.provider_limits("anthropic", ctx.site.id).values["rpm"] == 300

    assert {:error, message} =
             StandIns.save_provider_limits(ctx.admin, ctx.site.id, "anthropic", %{"rpm" => "-5"})

    assert is_binary(message)
    assert StandIns.provider_limits("anthropic", ctx.site.id).values["rpm"] == 300
    assert {:error, :refused} = StandIns.save_provider_limits(ctx.admin, ctx.site.id, "nope", %{})
  end

  test "a plugin is switched off for one site, and the engine cannot be", ctx do
    plugin = Enum.find(Sample.plugins(), &(not &1.core? and not &1.off?))
    engine = Enum.find(Sample.plugins(), & &1.core?)

    assert {:ok, _off} = StandIns.set_plugin(ctx.admin, ctx.site.id, plugin.id, false)
    refute StandIns.plugin_on?(plugin, ctx.site.id)
    assert StandIns.plugin_on?(plugin, ctx.other.id)

    assert {:error, :refused} = StandIns.set_plugin(ctx.admin, ctx.site.id, engine.id, false)
    assert StandIns.plugin_on?(engine, ctx.site.id)
  end

  test "the pipeline keeps a new order and a switched-off hook, the pinned hook first", ctx do
    %{before: [pinned | rest]} = StandIns.pipeline(ctx.site.id)
    assert pinned.pin?

    [first | others] = rest
    moved = [pinned | others ++ [%{first | on?: false}]]

    assert {:ok, _saved} = StandIns.save_pipeline(ctx.admin, ctx.site.id, %{before: moved})

    %{before: saved} = StandIns.pipeline(ctx.site.id)
    assert hd(saved).key == pinned.key
    assert List.last(saved).key == first.key

    assert StandIns.pipeline(ctx.other.id).before |> Enum.map(& &1.key) ==
             Enum.map([pinned | rest], & &1.key)
  end

  test "a hook of the engine stays on, even when it is saved off", ctx do
    %{error: hooks} = StandIns.pipeline(ctx.site.id)
    ask = Enum.find(hooks, &(&1.key == "engine.ask"))
    assert ask.lock?

    off = Enum.map(hooks, &if(&1.key == "engine.ask", do: %{&1 | on?: false}, else: &1))
    assert {:ok, _saved} = StandIns.save_pipeline(ctx.admin, ctx.site.id, %{error: off})

    assert Enum.find(StandIns.pipeline(ctx.site.id).error, &(&1.key == "engine.ask")).on?
  end

  test "a role must see to do anything, may publish only when it edits, and the owner stays whole",
       ctx do
    assert {:ok, kept} = StandIns.save_role(ctx.admin, ctx.site.id, "editor", ["see", "edit"])
    assert StandIns.role_abilities("editor", ctx.site.id) == kept

    assert {:error, _sentence} = StandIns.save_role(ctx.admin, ctx.site.id, "editor", ["edit"])

    assert {:error, _sentence} =
             StandIns.save_role(ctx.admin, ctx.site.id, "editor", ["see", "publish"])

    assert {:error, _sentence} = StandIns.save_role(ctx.admin, ctx.site.id, "owner", [])
    assert StandIns.role_abilities("owner", ctx.site.id) == StandIns.abilities()
  end

  test "a permission always keeps Owners", ctx do
    assert {:ok, ["Owners", "Editors"]} =
             StandIns.save_permission(ctx.admin, ctx.site.id, "open", ["Editors", "Owners"])

    assert StandIns.permission_roles("open", ctx.site.id) == ["Owners", "Editors"]
    assert {:error, _sentence} = StandIns.save_permission(ctx.admin, ctx.site.id, "open", [])
  end

  describe "tools" do
    setup do
      # All sites' values live in the settings cache outside the test's transaction.
      on_exit(fn ->
        for key <- ~w(automation.tools.policy automation.tools.off),
            do: MishkaCmsCore.Runtime.States.SettingsState.delete(nil, key)
      end)

      %{
        master: create_user_with_permissions!(["admin:dashboard:*"]),
        a: %Tools{name: "stand_in_test:thing:a"},
        b: %Tools{name: "stand_in_test:thing:b"}
      }
    end

    test "All sites' default reaches a site that set another tool, and the site's own value wins for its tool",
         ctx do
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, ctx.a, :never)
      {:ok, _set} = StandIns.set_tool_policy(ctx.master, nil, ctx.b, :ask)
      {:ok, _set} = StandIns.set_tool_policy(ctx.master, nil, ctx.a, :alone)

      assert StandIns.tool_policies(ctx.site.id) == %{ctx.a.name => :never, ctx.b.name => :ask}
      assert StandIns.tool_policies(ctx.other.id) == %{ctx.a.name => :alone, ctx.b.name => :ask}

      {:ok, _set} = StandIns.set_tool(ctx.master, nil, ctx.a, false)
      {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.b, false)
      assert StandIns.tools_off(ctx.site.id) == MapSet.new([ctx.a.name, ctx.b.name])

      {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.a, true)
      assert StandIns.tools_off(ctx.site.id) == MapSet.new([ctx.b.name])
      assert StandIns.tools_off(ctx.other.id) == MapSet.new([ctx.a.name])
    end

    test "Undo on each level puts back what that level held, so a site follows All sites again",
         ctx do
      assert StandIns.own_tool_policy(ctx.site.id, ctx.a.name) == nil
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, ctx.a, :never)
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, ctx.a, nil)
      assert StandIns.own_tool_policy(ctx.site.id, ctx.a.name) == nil

      {:ok, _set} = StandIns.set_tool_policy(ctx.master, nil, ctx.a, :ask)
      assert StandIns.tool_policies(ctx.site.id) == %{ctx.a.name => :ask}

      {:ok, _set} = StandIns.set_tool_policy(ctx.master, nil, ctx.a, nil)
      assert StandIns.tool_policies(nil) == %{}
      assert StandIns.tool_policies(ctx.site.id) == %{}

      {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.a, false)
      assert StandIns.own_tool_off(ctx.site.id, ctx.a.name) == true
      {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, ctx.a, nil)
      assert StandIns.own_tool_off(ctx.site.id, ctx.a.name) == nil
      assert StandIns.tools_off(ctx.site.id) == MapSet.new()
    end

    test "a save is announced on the site's topic, All sites' on every site's, a refusal never",
         ctx do
      for topic <- StandIns.topics(ctx.site.id),
          do: Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, topic)

      site_id = ctx.site.id
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, site_id, ctx.a, :ask)
      assert_receive {:automation_settings, ^site_id, "automation.tools.policy"}

      {:ok, _set} = StandIns.set_tool(ctx.master, nil, ctx.b, false)
      assert_receive {:automation_settings, nil, "automation.tools.off"}

      {:ok, _set} = StandIns.set_tool_policy(ctx.master, ctx.other.id, ctx.a, :ask)
      refute_received {:automation_settings, _site_id, _key}

      nobody =
        create_user_with_permissions!(["admin:dashboard:automation:library"], site_id: site_id)

      assert {:error, _refused} = StandIns.set_tool_policy(nobody, site_id, ctx.a, :never)
      refute_received {:automation_settings, _site_id, _key}
    end
  end
end
