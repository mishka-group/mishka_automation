# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.AgentActionsTest do
  @moduledoc """
  Automation's derived tools through the hub's door (#203, `MishkaAutomation.Hooks.AgentActions`):
  per area, a site admin acts on their own site and is refused another, a staff member without
  Automation's permission is refused, a master acts on any site by the `site` option; what waits
  for a person never runs, a master's included; a connection's secret and a hub key are never in
  an answer or in the call log; and a start from a run holds to the loop guard, the master's twin
  too.
  """
  # The hub's tools are plugins on global events, and the settings cache is the node's.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  alias MishkaAutomation.{
    CodingTask,
    Connection,
    Decisions,
    HubCall,
    HubClient,
    LevelChange,
    Project,
    Run,
    SavedTemplate,
    Workflow
  }

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Hub.Catalog
  alias MishkaAutomation.Test.{HubLua, StandInAgent}

  require Ash.Query

  @moduletag :capture_log
  @owner "admin:dashboard:automation:*"

  setup do
    people = people!([@owner])
    %{site: site, other: other, admin: admin, stranger: stranger} = people

    mine = create_project!([name: "Mine"], actor: admin, tenant: site.id)
    theirs = create_project!([name: "Theirs"], actor: stranger, tenant: other.id)
    draft = trigger_draft(%{"type" => "manual"})

    Map.merge(people, %{
      mine: mine,
      theirs: theirs,
      runnable: workflow!(mine, draft, admin, site),
      closed:
        workflow!(
          create_project!([name: "Closed"], actor: admin, tenant: site.id),
          draft,
          admin,
          site
        ),
      outsider: create_user_with_permissions!(["admin:dashboard:blog:post"], site_id: site.id)
    })
  end

  defp workflow!(project, draft, actor, site),
    do: published_workflow!([project_id: project.id, draft: draft], actor: actor, tenant: site.id)

  defp hub(user, site, opts \\ []),
    do: caller(user, site.id, Keyword.merge([group: "dev", read_only: false], opts))

  defp approved(caller, name, args),
    do: MishkaAutomation.Hub.Call.run(caller, name, args, asked: true)

  defp project_names(answer), do: for(%{"name" => name} <- answer["records"], do: name)

  defp calls(site), do: Ash.read!(HubCall, tenant: site.id, authorize?: false)

  describe "projects" do
    test "a site admin makes and lists its own site's projects, never another's", ctx do
      %{"id" => id} =
        ctx.admin
        |> hub(ctx.site)
        |> approved("automation:project:create", %{"input" => %{"name" => "By an agent"}})
        |> assert_allowed()

      assert Ash.get!(Project, id, tenant: ctx.site.id, authorize?: false).site_id == ctx.site.id

      names =
        ctx.admin
        |> hub(ctx.site)
        |> call_tool("automation:project:list")
        |> assert_allowed()
        |> project_names()

      assert "Mine" in names and "By an agent" in names
      refute "Theirs" in names

      ctx.admin
      |> hub(ctx.site)
      |> call_tool("automation:project:list", on_site(%{}, ctx.other))
      |> assert_site_refused()
    end

    test "a staff member without Automation's permission finds nothing and makes nothing", ctx do
      # Its policies certainly refuse them, so the tool is not theirs to find (#201).
      assert {:refused, :not_found} =
               ctx.outsider |> hub(ctx.site) |> call_tool("automation:project:list")

      ctx.outsider
      |> hub(ctx.site)
      |> approved("automation:project:create", %{"input" => %{"name" => "Not mine to make"}})
      |> assert_denied()

      refute Enum.any?(
               Ash.read!(Project, tenant: ctx.site.id, authorize?: false),
               &(&1.name == "Not mine to make")
             )
    end

    test "a master reads and makes another site's projects through the site option", ctx do
      names =
        ctx.master
        |> hub(ctx.site)
        |> call_tool("automation:project:list", on_site(%{}, ctx.other))
        |> assert_allowed()
        |> project_names()

      assert "Theirs" in names
      refute "Mine" in names

      %{"id" => id} =
        ctx.master
        |> hub(ctx.site)
        |> approved(
          "automation:project:create",
          on_site(%{"input" => %{"name" => "Over there"}}, ctx.other)
        )
        |> assert_allowed()

      assert Ash.get!(Project, id, tenant: ctx.other.id, authorize?: false).site_id ==
               ctx.other.id
    end

    test "a person's roles wait for a person, a master's call too", ctx do
      args = %{
        "input" => %{
          "project_id" => ctx.mine.id,
          "user_id" => ctx.outsider.id,
          "role" => "publisher"
        }
      }

      for user <- [ctx.admin, ctx.master],
          do:
            assert(
              {:refused, {:person, _line}} =
                user |> hub(ctx.site) |> approved("automation:project_member:add", args)
            )
    end
  end

  test "one check of a pack is made weaker by a person alone, never by an agent, a master's too",
       ctx do
    {:ok, pack} = Packs.row("content", ctx.admin)
    given = %{"check_id" => "text.links", "from" => "strict", "reason" => "It is in my way."}
    args = %{"id" => pack.id, "input" => given}

    for user <- [ctx.admin, ctx.master],
        name <- ["automation:check_pack:set_check", "automation:check_pack:ask_check"] do
      assert {:refused, {:person, _line}} = user |> hub(ctx.site) |> approved(name, args)
    end

    assert %{overrides: overrides} = Ash.reload!(pack, authorize?: false, tenant: ctx.site.id)
    assert overrides == %{}
  end

  describe "triggers and decisions" do
    test "a workflow's triggers are read on its own site, none by a stranger; an outsider does not find them",
         ctx do
      args = %{"workflow_id" => ctx.runnable.id}

      assert [_ | _] =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool("automation:trigger:of_workflow", args)
               |> assert_allowed()
               |> record_ids()

      assert [] =
               ctx.stranger
               |> hub(ctx.other)
               |> call_tool("automation:trigger:of_workflow", args)
               |> assert_allowed()
               |> record_ids()

      # Who may not open Workflows does not find the tool.
      ctx.outsider
      |> hub(ctx.site)
      |> call_tool("automation:trigger:of_workflow", args)
      |> assert_denied()

      ctx.outsider
      |> hub(ctx.site)
      |> approved("automation:trigger:add", %{
        "input" => %{"workflow_id" => ctx.runnable.id, "type" => "manual"}
      })
      |> assert_denied()

      assert [_ | _] =
               ctx.master
               |> hub(ctx.other)
               |> call_tool("automation:trigger:of_workflow", on_site(args, ctx.site))
               |> assert_allowed()
               |> record_ids()
    end

    test "a webhook's new secret and a card's answer wait for a person", ctx do
      for user <- [ctx.admin, ctx.master] do
        assert {:refused, {:person, _line}} =
                 user
                 |> hub(ctx.site)
                 |> approved("automation:trigger:new_secret", %{"id" => Ecto.UUID.generate()})

        assert {:refused, {:person, _line}} =
                 user
                 |> hub(ctx.site)
                 |> approved("automation:wait:answer", %{"id" => Ecto.UUID.generate()})
      end
    end

    test "the cards a person may answer are read as that person; an outsider finds none", ctx do
      assert [] =
               ctx.admin
               |> hub(ctx.site)
               |> call_tool("automation:wait:deck_waiting")
               |> assert_allowed()
               |> record_ids()

      assert {:refused, :not_found} =
               ctx.outsider |> hub(ctx.site) |> call_tool("automation:wait:deck_waiting")
    end
  end

  describe "connections and hub records" do
    setup ctx do
      secret = "agent-never-reads-" <> Ecto.UUID.generate()

      connection =
        [secret: secret, actor: ctx.admin, tenant: ctx.site.id]
        |> Generator.connection()
        |> Generator.generate()

      key =
        HubClient
        |> Ash.Changeset.for_create(:issue, %{name: "admins-agent", group: "dev"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )
        |> Ash.create!()

      %{secret: secret, connection: connection, key: key}
    end

    test "a connection's secret and a hub key are never in an answer or in the call log", ctx do
      token = ctx.key.__metadata__.token
      hub = hub(ctx.admin, ctx.site)

      connections = hub |> call_tool("automation:connection:read") |> assert_allowed()
      assert ctx.connection.id in record_ids(connections)

      keys = hub |> call_tool("automation:hub_client:hub_list") |> assert_allowed()
      assert ctx.key.id in record_ids(keys)

      said =
        JSON.encode!([connections, keys]) <>
          inspect(calls(ctx.site), limit: :infinity, printable_limit: :infinity)

      unshown = binary_part(token, 12, byte_size(token) - 12)
      for kept <- [ctx.secret, token, unshown], do: refute(said =~ kept)
    end

    test "no part of a webhook's secret is in an answer or in the call log",
         ctx do
      {:ok, trigger} =
        MishkaAutomation.add_trigger(
          %{
            type: "webhook",
            settings: %{"verify" => "address"},
            workflow_id: ctx.runnable.id
          },
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      answer =
        ctx.admin
        |> hub(ctx.site)
        |> call_tool("automation:trigger:of_workflow", %{
          "input" => %{"workflow_id" => ctx.runnable.id}
        })
        |> assert_allowed()

      assert trigger.id in record_ids(answer)
      refute Enum.any?(answer["records"], &Map.has_key?(&1, "secret_hint"))

      switched =
        ctx.admin
        |> hub(ctx.site)
        |> approved("automation:trigger:switch", %{
          "id" => trigger.id,
          "input" => %{"on" => false}
        })
        |> assert_allowed()

      # A change still answers its record, all but the secret.
      assert %{"id" => _id, "on" => false, "type" => "webhook"} = switched
      refute Map.has_key?(switched, "secret_hint")

      said = JSON.encode!([answer, switched]) <> inspect(calls(ctx.site), limit: :infinity)
      refute said =~ trigger.secret_hint

      # An outside server's key starts the same way: its first letters stay on the page.
      assert "key_hint" in MishkaAutomation.Hub.Limits.secret_fields(MishkaAutomation.HubServer)
    end

    test "a stranger reads none of the site's connections, an outsider does not find them; a master reads them by the site option",
         ctx do
      assert [] =
               ctx.stranger
               |> hub(ctx.other)
               |> call_tool("automation:connection:read")
               |> assert_allowed()
               |> record_ids()

      assert {:refused, :not_found} =
               ctx.outsider |> hub(ctx.site) |> call_tool("automation:connection:read")

      assert ctx.connection.id in (ctx.master
                                   |> hub(ctx.other)
                                   |> call_tool(
                                     "automation:connection:read",
                                     on_site(%{}, ctx.site)
                                   )
                                   |> assert_allowed()
                                   |> record_ids())
    end

    test "a connection, a key, an MCP and a server are made only by a person, a master's call too",
         ctx do
      for user <- [ctx.admin, ctx.master],
          {name, input} <- [
            {"automation:connection:create",
             %{"name" => "Typed by an agent", "kind" => "webhook_secret", "secret" => "s"}},
            {"automation:hub_client:issue", %{"name" => "made by an agent", "group" => "all"}},
            {"automation:hub_mcp:add", %{"name" => "made by an agent"}},
            {"automation:hub_server:add", %{"name" => "made by an agent"}},
            {"automation:tool_change:hub_group", %{"group" => "content", "off" => false}}
          ],
          do:
            assert(
              {:refused, {:person, _line}} =
                user |> hub(ctx.site) |> approved(name, %{"input" => input}),
              name
            )

      assert [_one] = Ash.read!(Connection, tenant: ctx.site.id, authorize?: false)
      assert [_one] = Ash.read!(HubClient, tenant: ctx.site.id, authorize?: false)
    end
  end

  describe "templates and trust" do
    test "a site's saved templates are read on it, by no stranger, and removed only by a person",
         ctx do
      {:ok, saved} =
        MishkaAutomation.save_template(%{workflow_id: ctx.runnable.id, name: "Kept by us"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      assert saved.id in (ctx.admin
                          |> hub(ctx.site)
                          |> call_tool("automation:saved_template:usable")
                          |> assert_allowed()
                          |> record_ids())

      refute saved.id in (ctx.stranger
                          |> hub(ctx.other)
                          |> call_tool("automation:saved_template:usable")
                          |> assert_allowed()
                          |> record_ids())

      # A removal with no undo is permanent (it asks first); the plugin's `:person` holds over it,
      # and the refusal says what only a person does (#201).
      for user <- [ctx.admin, ctx.master],
          do:
            assert(
              {:refused, {:person, _line}} =
                user
                |> hub(ctx.site)
                |> approved("automation:saved_template:destroy", %{"id" => saved.id})
            )

      assert {:ok, _kept} =
               Ash.get(SavedTemplate, saved.id, tenant: ctx.site.id, authorize?: false)
    end

    test "work is given to a coding agent only by a person, by whatever name it is called", ctx do
      %{machine: machine} = StandInAgent.agent!(Map.put(ctx, :project, ctx.mine))

      task =
        [project_id: ctx.mine.id, outside: true, actor: ctx.admin, tenant: ctx.site.id]
        |> Generator.coding_task()
        |> Generator.generate()

      names =
        for %{resource: CodingTask, name: name} = tool <- Catalog.tools(),
            :give in [tool.action, tool.master_action],
            do: name

      assert "automation:coding_task:give" in names
      given = %{"id" => task.id, "machine_id" => machine.id, "agent" => machine.agent}

      for {user, args} <- [
            {ctx.admin, given},
            {ctx.master, Map.put(given, "site", ctx.site.id)}
          ],
          name <- names do
        key = hub(user, ctx.site)
        assert {:refused, {:person, _line}} = call_tool(key, name, args)
        # Not with a person's yes to a card either, nor from a script, which finds no such tool.
        assert {:refused, {:person, _line}} = approved(key, name, args)
        HubLua.assert_hidden(key, name)
      end

      assert %{state: :ready, machine_id: nil, vouched_at: nil} =
               Ash.get!(CodingTask, task.id, tenant: ctx.site.id, authorize?: false)
    end

    test "a level is raised only by a person; the ledger is read on the site", ctx do
      for user <- [ctx.admin, ctx.master],
          do:
            assert(
              {:refused, {:person, _line}} =
                user
                |> hub(ctx.site)
                |> approved("automation:workflow:raise_level", %{"id" => ctx.runnable.id})
            )

      ctx.admin
      |> hub(ctx.site)
      |> call_tool("automation:level_change:ledger")
      |> assert_allowed()

      ctx.outsider
      |> hub(ctx.site)
      |> approved("automation:workflow:lower_level", %{
        "id" => ctx.runnable.id,
        "input" => %{"level" => 1, "reason" => "Not mine"}
      })
      |> assert_denied()

      %{"id" => id} =
        ctx.admin
        |> hub(ctx.site)
        |> approved("automation:workflow:lower_level", %{
          "id" => ctx.runnable.id,
          "input" => %{"level" => 1, "reason" => "Too early to run alone"}
        })
        |> assert_allowed()

      assert %{level: 1} = Ash.get!(Workflow, id, tenant: ctx.site.id, authorize?: false)

      assert [%{kind: :dropped, reason: "Too early to run alone"}] =
               LevelChange
               |> Ash.Query.filter(workflow_id == ^id and kind == :dropped)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    test "a workflow's own rule is set only by a person, by any name and with any yes", ctx do
      args = %{
        "id" => ctx.runnable.id,
        "input" => %{
          "rule" => %{"runs" => 500, "in_a_row" => 500, "drop_after" => 1, "drop_checks" => 1}
        }
      }

      names =
        for %{resource: Workflow, name: name} = tool <- Catalog.tools(),
            :set_trust_rule in [tool.action, tool.master_action],
            do: name

      assert "automation:workflow:set_trust_rule" in names

      for {user, args} <- [{ctx.admin, args}, {ctx.master, Map.put(args, "site", ctx.site.id)}],
          name <- names do
        key = hub(user, ctx.site)
        assert {:refused, {:person, _line}} = call_tool(key, name, args)
        assert {:refused, {:person, _line}} = approved(key, name, args)
        HubLua.assert_hidden(key, name)
      end

      assert Ash.get!(Workflow, ctx.runnable.id, tenant: ctx.site.id, authorize?: false).trust_rule ==
               nil
    end

    test "a workflow made with no project names the input to send", ctx do
      refused =
        ctx.admin
        |> hub(ctx.site)
        |> approved("automation:workflow:create", %{"input" => %{"name" => "No project"}})

      assert %{"errors" => [%{"code" => "required", "fields" => ["project_id"]}]} =
               MishkaAutomation.Hub.Error.of(refused)
    end

    test "an agent makes a workflow and a copy of one, each with its row in the ledger", ctx do
      %{"id" => made} =
        ctx.admin
        |> hub(ctx.site)
        |> approved("automation:workflow:create", %{
          "input" => %{"name" => "Made by an agent", "project_id" => ctx.mine.id}
        })
        |> assert_allowed()

      %{"id" => copy} =
        ctx.admin
        |> hub(ctx.site)
        |> approved("automation:workflow:duplicate", %{
          "input" => %{"workflow_id" => ctx.runnable.id}
        })
        |> assert_allowed()

      assert %{level: 1, draft: %{} = draft} =
               Ash.get!(Workflow, made, tenant: ctx.site.id, authorize?: false)

      assert get_in(draft, ["limits", "level"]) in [nil, 1]

      for id <- [made, copy],
          do:
            assert(
              [%{kind: :created}] =
                LevelChange
                |> Ash.Query.filter(workflow_id == ^id)
                |> Ash.read!(tenant: ctx.site.id, authorize?: false)
            )
    end
  end

  describe "settings" do
    @rules %{
      "remind_after" => 120,
      "ends_after" => 4,
      "on_end" => "next",
      "channels" => ["admin"],
      "quiet_hours" => false
    }

    test "a site admin's agent saves its own site's cards' reminders, never another site's",
         ctx do
      before = Decisions.Settings.get(ctx.other.id)
      MishkaCmsCore.Settings.put(Decisions.Settings.keys().remind_most, 5, site_id: ctx.site.id)
      hub = hub(ctx.admin, ctx.site)

      assert {:asked, %{call: _call}} =
               call_tool(hub, "automation:decisions_rules_form:save", %{"input" => @rules})

      hub
      |> approved("automation:decisions_rules_form:save", %{"input" => @rules})
      |> assert_allowed()

      # What the call does not name stays.
      assert %{remind_after: 120, remind_most: 5, ends_after: 4, on_end: "next"} =
               Decisions.Settings.get(ctx.site.id)

      assert Decisions.Settings.get(ctx.other.id) == before

      assert {:refused, :site} =
               approved(hub, "automation:decisions_rules_form:save", %{
                 "input" => @rules,
                 "site" => ctx.other.id
               })
    end

    test "a master's agent saves the site it names, as that site's admin", ctx do
      ctx.master
      |> hub(ctx.site)
      |> approved("automation:decisions_rules_form:save", %{
        "input" => Map.put(@rules, "on_end", "owner"),
        "site" => ctx.other.id
      })
      |> assert_allowed()

      assert %{on_end: "owner"} = Decisions.Settings.get(ctx.other.id)
      refute Decisions.Settings.get(ctx.site.id).on_end == "owner"
    end

    test "a site admin's agent reads the lists a page computes for its site", ctx do
      answer =
        ctx.admin
        |> hub(ctx.site)
        |> call_tool("automation:step_type_field:read", %{
          "input" => %{"step_type" => "approval"}
        })
        |> assert_allowed()

      assert [_field | _more] = answer["records"]

      for name <- [
            "automation:memory_workflow:read",
            "automation:step_type_hook:read",
            "automation:step_type_workflow:read",
            "automation:hub_site_rule:read"
          ],
          do: refute(match?({:refused, :not_found}, call_tool(hub(ctx.admin, ctx.site), name)))
    end

    test "a limit waits for a person, for a site admin and a master alike", ctx do
      for user <- [ctx.admin, ctx.master] do
        assert {:refused, {:person, _line}} =
                 user
                 |> hub(ctx.site)
                 |> approved("automation:settings_limits_form:save", %{
                   "input" => %{"limits" => %{}}
                 })
      end
    end

    test "a form's save refuses a tenant that is not the person's own site", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               Decisions.RulesForm
               |> Ash.Changeset.for_create(:save, @rules, actor: ctx.admin, tenant: ctx.other.id)
               |> Ash.create()

      assert Decisions.Settings.get(ctx.other.id).on_end != "next"
    end
  end

  describe "a start by its input" do
    test "with no choice of the site, a sandbox run runs alone and a run for real asks first, a master's twin too",
         ctx do
      for {user, args} <- [{ctx.admin, %{}}, {ctx.master, %{"site" => ctx.site.id}}] do
        hub = hub(user, ctx.site)
        input = %{"workflow_id" => ctx.runnable.id}

        assert {:ok, _run} =
                 call_tool(
                   hub,
                   "automation:run:start",
                   Map.put(args, "input", Map.put(input, "sandbox", true))
                 )

        for real <- [input, Map.put(input, "sandbox", false)],
            do:
              assert(
                {:asked, %{call: _call}} =
                  call_tool(hub, "automation:run:start", Map.put(args, "input", real))
              )
      end
    end

    test "with the Library set to run alone, a run for real still asks first, sent or left out; a sandbox run runs alone",
         ctx do
      {:ok, _set} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(
          ctx.master,
          ctx.site.id,
          MishkaAutomation.Tools.of("automation:run:start"),
          :alone
        )

      hub = hub(ctx.admin, ctx.site)

      for input <- [%{}, %{"sandbox" => false}] do
        assert {:asked, %{call: _call}} =
                 call_tool(
                   hub,
                   "automation:run:start",
                   %{"input" => Map.put(input, "workflow_id", ctx.runnable.id)}
                 )
      end

      assert {:ok, _run} =
               call_tool(hub, "automation:run:start", %{
                 "input" => %{"workflow_id" => ctx.runnable.id, "sandbox" => true}
               })
    end
  end

  describe "the loop guard through a derived start" do
    setup ctx do
      run = start_run!(%{workflow_id: ctx.runnable.id}, actor: ctx.admin, tenant: ctx.site.id)
      %{origin: Origin.of_run(run), run: run}
    end

    defp start(caller, workflow),
      do: approved(caller, "automation:run:start", %{"input" => %{"workflow_id" => workflow.id}})

    test "a call from a run never starts its own workflow again, a master's twin too", ctx do
      ref = watch_telemetry([Origin.stopped_event()])

      for user <- [ctx.admin, ctx.master] do
        user |> hub(ctx.site, origin: ctx.origin) |> start(ctx.runnable) |> assert_denied()
        assert_receive {_event, ^ref, _measures, %{reason: :same_workflow, workflow_id: id}}
        assert id == ctx.runnable.id
      end

      %{"id" => id} =
        ctx.master |> hub(ctx.site, origin: ctx.origin) |> start(ctx.closed) |> assert_allowed()

      run = Ash.get!(Run, id, tenant: ctx.site.id, authorize?: false)
      assert {run.signal_depth, run.started_by_kind} == {1, :bot}

      deep = %{ctx.origin | depth: Origin.limit(ctx.site.id)}
      ctx.master |> hub(ctx.site, origin: deep) |> start(ctx.closed) |> assert_denied()
      assert_receive {_event, ^ref, _measures, %{reason: :too_deep}}
    end

    test "a failed run started again from a call of its own run is refused, a master's twin too",
         ctx do
      failed =
        ctx.run
        |> Ash.Changeset.for_update(:progress, %{current_step_id: "trigger"}, authorize?: false)
        |> Ash.update!()
        |> Ash.Changeset.for_update(:fail, %{error: "it broke"}, authorize?: false)
        |> Ash.update!()

      ref = watch_telemetry([Origin.stopped_event()])

      for user <- [ctx.admin, ctx.master] do
        user
        |> hub(ctx.site, origin: Origin.of_run(failed))
        |> approved("automation:run:start_from", %{"input" => %{"run_id" => failed.id}})
        |> assert_denied()

        assert_receive {_event, ^ref, _measures, %{reason: :same_workflow}}
      end
    end
  end

  describe "a change by id of another site's record" do
    test "is refused at once with no card, and one of the site's own still asks first", ctx do
      theirs =
        workflow!(ctx.theirs, trigger_draft(%{"type" => "manual"}), ctx.stranger, ctx.other)

      hub = hub(ctx.admin, ctx.site)

      assert {:refused, {:check, sentence}} =
               call_tool(hub, "automation:workflow:archive", %{"id" => theirs.id})

      assert sentence =~ "No record of this id is here"
      assert Ash.read!(MishkaAutomation.Wait, tenant: ctx.site.id, authorize?: false) == []

      assert Ash.get!(Workflow, theirs.id, tenant: ctx.other.id, authorize?: false).archived_at ==
               nil

      assert {:asked, %{status: "waiting"}} =
               call_tool(hub, "automation:workflow:archive", %{"id" => ctx.runnable.id})
    end
  end
end
