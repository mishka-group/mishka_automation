# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Trust.BlockRuleTest do
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.{BlockRule, Scope}

  setup :automation_site

  test "a pattern names one step type, or many with *" do
    assert BlockRule.blocks?("http", "http")
    refute BlockRule.blocks?("http", "http_check")
    assert BlockRule.blocks?("deploy.*", "deploy.production")
    refute BlockRule.blocks?("deploy.*", "deployer.run")
    assert BlockRule.blocks?("*.delete", "shop.delete")
    refute BlockRule.blocks?("shop.delete", "shop.refund")
  end

  test "a pattern names a tool a CMS tool step calls, or many with *" do
    uninstall = %{
      "type" => "cms.tool_call",
      "settings" => %{"tool" => "installer:library:uninstall"}
    }

    assert BlockRule.blocks_step?("installer:library:uninstall", uninstall)
    assert BlockRule.blocks_step?("installer:*", uninstall)
    assert BlockRule.blocks_step?("cms.tool_call", uninstall)
    refute BlockRule.blocks_step?("installer:library:install", uninstall)

    refute BlockRule.blocks_step?("installer:*", %{
             "type" => "http",
             "settings" => %{"tool" => "installer:x"}
           })

    assert BlockRule.blocks_step?("http", %{"type" => "http"})
    refute BlockRule.blocks_step?("http", %{})
    assert BlockRule.blocks?("blog:*:destroy", "blog:blog_post:destroy")
  end

  test "a site admin blocks a kind of step on their own site; another site never sees it", ctx do
    {:ok, rule} = MishkaAutomation.block_step("deploy.*", "A person deploys.", opts(ctx))
    assert {rule.site_id, rule.by_id} == {ctx.site.id, ctx.admin.id}

    assert {:error, %Ash.Error.Invalid{errors: [taken]}} =
             MishkaAutomation.block_step("deploy.*", "Twice.", opts(ctx))

    assert {taken.field, taken.message} == {:pattern, "This is already blocked."}

    assert {:error, _bad} = MishkaAutomation.block_step("Deploy now!", "Bad.", opts(ctx))

    other = automation_site(%{})
    assert Ash.read!(BlockRule, opts(other)) == []
    assert [%{pattern: "deploy.*"}] = Ash.read!(BlockRule, opts(ctx))
  end

  test "only an admin of Automation adds or lifts a rule; a master does it on any site", ctx do
    publisher =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.block_step("http", "No.", opts(ctx, publisher))

    master = create_user_with_permissions!(["*"])
    params = %{pattern: "http", why: "No calls out."}
    {:ok, rule} = Scope.create(BlockRule, :create, params, master, ctx.site.id)
    assert rule.site_id == ctx.site.id

    assert {:error, %Ash.Error.Forbidden{}} = Scope.destroy(rule, :destroy, publisher)
    assert :ok = Scope.destroy(rule, :destroy, master)
    assert Ash.read!(BlockRule, opts(ctx)) == []
  end

  test "a master acting in a picked site with a narrow permission adds, reads and lifts a rule",
       ctx do
    master = create_user_with_permissions!(["admin:dashboard:automation:workflow"])
    acting = MishkaCmsCore.Accounts.AdminSite.acting(master, ctx.site.id)

    {:ok, rule} =
      Scope.create(
        BlockRule,
        :create,
        %{pattern: "http", why: "No calls out."},
        acting,
        ctx.site.id
      )

    assert [%{pattern: "http"}] = Ash.read!(BlockRule, actor: acting, tenant: ctx.site.id)
    assert :ok = Scope.destroy(rule, :destroy, acting)
    assert Ash.read!(BlockRule, opts(ctx)) == []
  end
end
