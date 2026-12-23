# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.PageNumbersTest do
  @moduledoc """
  The hub pages' numbers that were missing (#199): an MCP's calls today by tool and by person
  (`MishkaAutomation.Hub.Numbers.calls_today/5`), the steps of the site's workflows that call an
  outside server's tools (`server_steps/2`) and the tools a client sees
  (`MishkaAutomation.Hub.Page.Facts.tools_seen/1`). Each equals the rows the test made on one
  site and not the other, another day's and another group's calls never count, each is one read,
  and All sites reads nothing.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Hub.{Catalog, Numbers}
  alias MishkaAutomation.Hub.Page.Facts
  alias MishkaAutomation.Hub.Protocol.Full
  alias MishkaAutomation.HubCall
  alias MishkaCmsCore.Test.Factory

  @now ~U[2026-12-13 10:30:00Z]
  @today ~U[2026-12-13 08:00:00Z]

  setup :automation_site

  setup ctx do
    :ok =
      MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    %{other: create_site!()}
  end

  defp call!(site_id, attrs) do
    Ash.Seed.seed!(
      HubCall,
      Map.merge(
        %{
          site_id: site_id,
          group: "dev",
          tool: "workflows.read",
          outcome: :ok,
          inserted_at: @today
        },
        Map.new(attrs)
      )
    )
  end

  describe "calls today of one MCP" do
    test "by tool: only today's calls of the group on the site count, one query", ctx do
      for _n <- 1..3, do: call!(ctx.site.id, tool: "workflows.read")
      call!(ctx.site.id, tool: "runs.read")
      call!(ctx.site.id, tool: "workflows.read", group: "read")
      call!(ctx.site.id, tool: "workflows.read", inserted_at: ~U[2026-12-12 23:59:00Z])
      call!(ctx.other.id, tool: "workflows.read")

      {{:ok, calls}, queries} =
        queries(fn ->
          Numbers.calls_today(
            ctx.site.id,
            "dev",
            :tool,
            ~w(workflows.read runs.read runs.start),
            @now
          )
        end)

      assert calls == %{"workflows.read" => 3, "runs.read" => 1, "runs.start" => 0}
      assert [_] = queries
    end

    test "by person: each person's calls of the group today", ctx do
      one = Factory.create_user_with_permissions!([], site_id: ctx.site.id)
      two = Factory.create_user_with_permissions!([], site_id: ctx.site.id)
      call!(ctx.site.id, user_id: one.id)
      call!(ctx.site.id, user_id: one.id, tool: "runs.read")
      call!(ctx.site.id, user_id: two.id, group: "read")
      call!(ctx.other.id, user_id: two.id)

      assert {:ok, calls} =
               Numbers.calls_today(ctx.site.id, "dev", :user_id, [one.id, two.id], @now)

      assert calls == %{one.id => 2, two.id => 0}
    end

    test "All sites and no value read nothing", ctx do
      assert {{:ok, nothing}, []} =
               queries(fn -> Numbers.calls_today(nil, "dev", :tool, ["runs.read"], @now) end)

      assert nothing == %{}

      assert {{:ok, nothing}, []} =
               queries(fn -> Numbers.calls_today(ctx.site.id, "dev", :tool, [], @now) end)

      assert nothing == %{}
    end
  end

  describe "the steps that use an outside server" do
    defp draft(tools) do
      %{
        "meta" => %{"name" => "Uses a server"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" =>
          for {tool, at} <- Enum.with_index(tools) do
            %{
              "id" => "use#{at}",
              "group" => "g",
              "type" => "cms.tool_call",
              "name" => "Use #{at}",
              "settings" => %{"tool" => tool, "args" => %{}}
            }
          end
      }
    end

    test "counts the steps and workflows of the site that call its tools, in one read", ctx do
      create_workflow!(
        %{project_id: ctx.project.id, draft: draft(~w(outside:crm:find outside:crm:add))},
        opts(ctx)
      )

      create_workflow!(
        %{project_id: ctx.project.id, draft: draft(~w(outside:crm:find outside:shop:list))},
        opts(ctx)
      )

      create_workflow!(%{project_id: ctx.project.id, draft: draft(~w(workflows.read))}, opts(ctx))

      {{:ok, steps}, queries} =
        queries(fn -> Numbers.server_steps(ctx.site.id, ~w(crm shop mail)) end)

      assert steps == %{
               "crm" => %{steps: 3, workflows: 2},
               "shop" => %{steps: 1, workflows: 1},
               "mail" => %{steps: 0, workflows: 0}
             }

      assert [_] = queries

      assert {:ok, %{"crm" => %{steps: 0, workflows: 0}}} =
               Numbers.server_steps(ctx.other.id, ["crm"])

      assert {{:ok, %{}}, []} = queries(fn -> Numbers.server_steps(nil, ["crm"]) end)
      assert {{:ok, %{}}, []} = queries(fn -> Numbers.server_steps(ctx.site.id, []) end)
    end

    test "a published workflow counts the steps of the version that runs, not its draft, in one read",
         ctx do
      for {prefix, tools} <- [{"crm", ~w(find add)}, {"shop", ~w(list)}] do
        Ash.Seed.seed!(MishkaAutomation.HubServer, %{
          site_id: ctx.site.id,
          name: prefix,
          url: "https://#{prefix}.example.com/mcp",
          auth: "none",
          prefix: prefix,
          health: :healthy,
          tools: for(tool <- tools, do: %{"name" => tool, "description" => "#{tool}."})
        })
      end

      ~w(outside:crm:find outside:crm:add outside:shop:list)
      |> draft()
      |> then(&published_workflow!(%{project_id: ctx.project.id, draft: &1}, opts(ctx)))
      |> MishkaAutomation.save_draft!(draft(~w(outside:crm:find workflows.read)), opts(ctx))

      {{:ok, steps}, queries} =
        queries(fn -> Numbers.server_steps(ctx.site.id, ~w(crm shop)) end)

      assert steps == %{
               "crm" => %{steps: 2, workflows: 1},
               "shop" => %{steps: 1, workflows: 1}
             }

      assert [_] = queries
    end
  end

  describe "the tools a client sees" do
    test "the count its next call is handed, nil once it cannot connect", ctx do
      admin =
        Factory.create_user_with_permissions!(
          ["admin:dashboard:automation:hub:keys", "admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      key =
        Generator.generate(
          Generator.hub_key(group: "read", name: "sees", actor: admin, tenant: ctx.site.id)
        )

      {:ok, caller} = MishkaAutomation.Hub.Auth.caller_of(key)
      seen = Facts.tools_seen(key)
      assert seen > 0
      assert seen == length(Catalog.for(caller, "read"))

      revoked = Ash.Seed.update!(key, %{revoked_at: DateTime.utc_now()})
      assert Facts.tools_seen(revoked) == nil
    end

    test "a full list's card says how many its agent's list leaves out", ctx do
      master = Factory.create_user_with_permissions!(["*"])
      {:ok, _} = MishkaCmsCore.Settings.put(Full.budget_key(), 0, site_id: ctx.site.id)

      key =
        Generator.generate(
          Generator.hub_key(group: "read", name: "full", actor: master, tenant: ctx.site.id)
        )

      {:ok, caller} = MishkaAutomation.Hub.Auth.caller_of(key)
      held = Facts.tools_held(key)

      assert held.sees == length(Catalog.for(caller, "read"))
      assert held.sees - held.unlisted == length(Full.definitions(caller, "read"))
      assert held.asks in 0..held.sees
    end
  end
end
