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

    assert message =~ "names a model no provider offers"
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

    assert message =~ "a whole number between"
    assert StandIns.provider_limits("anthropic", ctx.site.id).values["rpm"] == 300
    assert {:error, :refused} = StandIns.save_provider_limits(ctx.admin, ctx.site.id, "nope", %{})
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
