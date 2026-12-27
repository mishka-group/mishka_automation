# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunReadsOwnRowsTest do
  @moduledoc """
  The records outside Knowledge that belong to one person alone (`Resources.Checks.OwnRow`): their
  agent keys, their hub calls and sign-ins, their linked chat accounts and the codes that
  link one, the files they asked for, their bulk actions and their captures. The person reads theirs, a run that acts for them reads none (ADR 0037), and
  what a permission opens stays open in a run. Knowledge's are in
  `MishkaAutomation.Knowledge.RunReadsTest`.

  A resource that opens rows to "their own" person in any other way fails the first test until it
  is named here, with why its rows are not one person's alone.
  """

  # The hub's groups and the settings cache are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.HubLua, only: [caller: 3, lua_eval: 2]
  import MishkaAutomation.Test.HubToolCase, only: [assert_allowed: 1, call_tool: 3]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{
    BulkRow,
    BulkWork,
    ChannelIdentity,
    ChannelLinkCode,
    CodingMachine,
    HubCall,
    HubClient,
    HubServer,
    HubSignIn
  }

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.{KnowledgeCapture, KnowledgeRead, KnowledgeSearch}
  alias MishkaAutomation.{LedgerExport, LogExport, RunExport}
  alias MishkaAutomation.{PromptShadow, PromptShadowAnswer}
  alias MishkaAutomation.Resources.Checks.OwnRow
  alias MishkaAutomation.{Run, Scope, ThemeImport, Version}
  alias MishkaAutomation.Test.Hub
  alias MishkaCmsCore.Install.Extensions
  alias MishkaCmsCore.Notify.Notification

  # An area of the theme too: who may write none of a theme reads no import, not even their own.
  @area ["admin:dashboard:automation:*", "admin:dashboard:runtime:layout"]

  # Everything of Automation but the hub's settings.
  @keyholder [
    "admin:dashboard:automation:workflow:*",
    "admin:dashboard:automation:run:*",
    "admin:dashboard:automation:hub:keys",
    "admin:dashboard:runtime:layout"
  ]

  # Rows a policy opens to a person by their id that others of the site or the project read too.
  @shared %{
    MishkaAutomation.BotItem => "what reached a bot, which readers of Knowledge read too",
    MishkaAutomation.Budget => "a cap, which every reader of Trust sees",
    MishkaAutomation.KnowledgeItem => "its read policy is KnowledgeReach's",
    MishkaAutomation.KnowledgeShareRequest => "its read policy is KnowledgeReach's",
    MishkaAutomation.Project => "its members' project",
    MishkaAutomation.Run => "the workflow's owner, of a run others read",
    MishkaAutomation.SavedTemplate => "its maker changes it, the gallery shows it",
    MishkaAutomation.Wait => "a card, which its project's people read",
    MishkaAutomation.Workflow => "its maker's place in a project others are in"
  }

  # Read by a permission, and changed by their own person too: a run that acts for them changes none.
  @changed [CodingMachine]

  # In `MishkaAutomation.Knowledge.RunReadsTest`.
  @knowledge [KnowledgeRead, KnowledgeSearch]

  setup do
    site = create_site!(name: "site")
    admin = create_user_with_permissions!(@area, site_id: site.id)
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    person = create_user_with_permissions!(@keyholder, site_id: site.id)
    project = create_project!(%{name: "Shop"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, person: person, project: project}
  end

  defp in_run(person), do: Origin.acting(person, %{run_id: Ash.UUID.generate()})

  defp ids(resource, opts) do
    case Ash.read(resource, opts) do
      {:ok, rows} -> Enum.map(rows, & &1.id)
      {:error, _refused} -> []
    end
  end

  defp policies(resource) do
    for policy <- Ash.Policy.Info.policies(resource), check <- policy.policies, do: check
  end

  # One row of each, `person`'s own.
  defp own!(ctx, person) do
    at = System.unique_integer([:positive])
    key = Hub.hub_key!(name: "quillfeather-#{at}", actor: person, tenant: ctx.site.id)
    person |> caller(ctx.site.id, []) |> call_tool("automation:run:read", %{})

    server =
      Ash.Seed.seed!(HubServer, %{
        site_id: ctx.site.id,
        name: "Issues #{at}",
        url: "https://issues#{at}.example.com/mcp",
        auth: "oauth",
        prefix: "issues#{at}"
      })

    sign_in =
      Ash.Seed.seed!(HubSignIn, %{
        site_id: ctx.site.id,
        server_id: server.id,
        user_id: person.id,
        sealed_token: "sealed"
      })

    capture =
      Ash.Seed.seed!(KnowledgeCapture, %{
        site_id: ctx.site.id,
        by_id: person.id,
        source: "text",
        title: "Quillfeather"
      })

    mine = %{site_id: ctx.site.id, user_id: person.id, expires_at: DateTime.utc_now()}
    work = Ash.Seed.seed!(BulkWork, Map.merge(mine, %{kind: :pause, total: 1}))

    row =
      Ash.Seed.seed!(BulkRow, %{
        site_id: ctx.site.id,
        work_id: work.id,
        workflow_id: Ash.UUID.generate(),
        name: "One",
        position: 1
      })

    chat =
      [actor: ctx.admin, tenant: ctx.site.id]
      |> Generator.channel_account()
      |> Generator.generate()

    linked =
      Ash.Seed.seed!(ChannelIdentity, %{
        site_id: ctx.site.id,
        account_id: chat.id,
        external_id: "#{at}",
        user_id: person.id
      })

    code =
      Ash.Seed.seed!(ChannelLinkCode, %{
        site_id: ctx.site.id,
        account_id: chat.id,
        user_id: person.id,
        code_hash: "#{at}",
        until: DateTime.add(DateTime.utc_now(), 900)
      })

    [call | _more] = Ash.read!(HubCall, tenant: ctx.site.id, authorize?: false)

    %{
      HubClient => key.id,
      HubCall => call.id,
      HubSignIn => sign_in.id,
      KnowledgeCapture => capture.id,
      BulkWork => work.id,
      BulkRow => row.id,
      ChannelIdentity => linked.id,
      ChannelLinkCode => code.id,
      RunExport => Ash.Seed.seed!(RunExport, mine).id,
      LogExport => Ash.Seed.seed!(LogExport, mine).id,
      LedgerExport => Ash.Seed.seed!(LedgerExport, mine).id,
      ThemeImport =>
        Ash.Seed.seed!(ThemeImport, %{
          site_id: ctx.site.id,
          user_id: person.id,
          from: "Shop",
          bundle: %{},
          items: []
        }).id
    }
  end

  test "every record a policy opens to one person is one person's by OwnRow, or is named here",
       ctx do
    resources = Ash.Domain.Info.resources(MishkaAutomation)

    by_id =
      for resource <- resources,
          check <- policies(resource),
          check.check_module != OwnRow,
          inspect(check.check_opts) =~ "{:_actor, :id}",
          uniq: true,
          do: resource

    assert Enum.sort(by_id) == Enum.sort(Map.keys(@shared))

    own = for r <- resources, Enum.any?(policies(r), &(&1.check_module == OwnRow)), do: r
    assert Enum.sort(own) == Enum.sort(@knowledge ++ @changed ++ Map.keys(own!(ctx, ctx.person)))
  end

  test "a person reads their own, and a run that acts for them none, whoever they are", ctx do
    for person <- [ctx.person, ctx.admin] do
      own = own!(ctx, person)
      by_hand = opts(ctx, person)
      by_origin = [context: %{shared: %{automation_origin: %{run_id: nil}}}] ++ by_hand

      open =
        if person == ctx.admin,
          do: [ChannelIdentity, ChannelLinkCode, HubCall, HubClient, HubSignIn],
          else: []

      for {resource, id} <- own do
        assert {resource, id in ids(resource, by_hand)} == {resource, true}

        for run <- [opts(ctx, in_run(person)), by_origin] do
          assert {resource, id in ids(resource, run)} == {resource, resource in open}
          assert {resource, Ash.count!(resource, run) > 0} == {resource, resource in open}
        end
      end
    end
  end

  test "nobody signed in is refused a person's own rows and a project's, not answered an empty list",
       ctx do
    nobody = [actor: nil, tenant: ctx.site.id, authorize_with: :error]

    for resource <- [PromptShadow, PromptShadowAnswer | Map.keys(own!(ctx, ctx.person))] do
      assert {^resource, {:error, %Ash.Error.Forbidden{}}} =
               {resource, Ash.read(resource, nobody)}
    end
  end

  test "the owner of a machine unpairs it by hand, and a run that acts for them does not", ctx do
    machine =
      [owner_id: ctx.person.id, project_ids: [ctx.project.id], actor: ctx.admin]
      |> Keyword.put(:tenant, ctx.site.id)
      |> Generator.coding_machine()
      |> Generator.generate()

    unpair = &CodingMachine.change(machine, :unpair, %{why: "Sold"}, &1)
    assert {:error, %Ash.Error.Forbidden{}} = unpair.(in_run(ctx.person))
    assert {:ok, _unpaired} = unpair.(ctx.person)
  end

  test "an agent of the person lists their keys, and a run's script does not", ctx do
    own!(ctx, ctx.person)
    code = ~S'return hub.call("automation:hub_client:hub_list", {})'
    origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}

    by_hand = ctx.person |> caller(ctx.site.id, group: "dev") |> lua_eval(code)
    in_run = ctx.person |> caller(ctx.site.id, group: "dev", origin: origin) |> lua_eval(code)

    assert inspect(by_hand, limit: :infinity) =~ "quillfeather-"
    refute inspect(in_run, limit: :infinity) =~ "quillfeather-"
  end

  describe "the notifications of a person" do
    setup ctx do
      Ash.Seed.seed!(Notification, %{
        site_id: ctx.site.id,
        user_id: ctx.admin.id,
        type: "export",
        title: "Quillfeather export is ready"
      })

      %{tool: "notify:notification:read"}
    end

    test "their agent reads them, and an agent in a run is told it may not", ctx do
      by_key = ctx.admin |> caller(ctx.site.id, []) |> call_tool(ctx.tool, %{})
      assert by_key |> assert_allowed() |> inspect() =~ "Quillfeather"

      origin = %{workflow_id: Ash.UUID.generate(), run_id: Ash.UUID.generate(), depth: 0}
      in_run = caller(ctx.admin, ctx.site.id, origin: origin)
      refute in_run |> call_tool(ctx.tool, %{}) |> inspect() =~ "Quillfeather"
    end

    test "a \"Use a CMS tool\" step holds the publish, and one that is live stops, each saying why",
         ctx do
      draft = %{
        "meta" => %{"name" => "Bell"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [
          %{
            "id" => "bell",
            "group" => "g",
            "name" => "Bell",
            "type" => "cms.tool_call",
            "retry" => %{"max_attempts" => 1},
            "settings" => %{"tool" => "workflows.read", "args" => %{"id" => "{{input.id}}"}}
          }
        ]
      }

      by = opts(ctx, ctx.admin)
      settings = ["steps", Access.at(0), "settings"]
      bell = %{"tool" => ctx.tool, "args" => %{}}
      reads_bell = put_in(draft, settings, bell)
      held = create_workflow!(%{project_id: ctx.project.id, draft: reads_bell}, by)
      assert {:error, refused} = MishkaAutomation.publish_workflow(held, %{}, by)
      assert unmarked(Exception.message(refused)) =~ "reads what belongs to one person alone"

      # As one that was published before its tool was closed to runs.
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, by)
      live = Ash.get!(Version, workflow.live_version_id, tenant: ctx.site.id, authorize?: false)
      Ash.Seed.update!(live, %{definition: put_in(live.definition, settings, bell)})

      {:ok, run} =
        Scope.create(Run, :start, %{workflow_id: workflow.id, input: %{}}, ctx.admin, ctx.site.id)

      drain()
      run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
      assert run.state == :failed
      refute inspect(run.data, limit: :infinity) =~ "Quillfeather"
      assert to_string(run.error) =~ "belongs to one person"
    end
  end
end
