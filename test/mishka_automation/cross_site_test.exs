# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CrossSiteTest do
  @moduledoc """
  Nothing of one site reaches another (#44), for every resource of the domain with rows of a site:
  the list is read from `Ash.Domain.Info.resources(MishkaAutomation)`, so a resource added later
  is covered here, and fails until `world!/0` makes a row of it.

  Two sites, A and B, get a row of every resource each, made through the resources' own actions
  (`MishkaAutomation.Test.Factory`, `MishkaAutomation.Dev.Generator`, a run the engine drains up
  to its card); a third site has none. Then:

    * the empty site reads `[]` and counts 0 through every read of every resource, given A's ids;
    * site B, given A's ids (a run, a workflow, a gate, a search that matches), reads none of A's
      rows through any read, under its own tenant and under none;
    * each site reads its own rows, and a master reads them on every site and all at once
      (a person's export stays that person's); a row only the engine reads, no one reads;
    * site B's admin, and a master on site B, cannot write a row that names a row or a person of
      site A, while the same write naming site B's own is made (`references/0`); every write that
      takes another row's id is in that list or is the engine's own, which no person may run.

  The module seeds once (`module_sandbox/0`); a write is tried in a transaction that is rolled
  back, so every test reads the rows the seed made.
  """
  use MishkaAutomation.Test.Case, async: false

  @moduletag :capture_log

  require Ash.Query

  alias MishkaAutomation.Dev.Generator

  alias MishkaAutomation.{
    Alert,
    Bot,
    BotHold,
    BotItem,
    BotRule,
    BotTalk,
    BotTeam,
    BotTool,
    Branch,
    CheckPack,
    CodingFile,
    CodingLine,
    CodingMachine,
    CodingMessage,
    CodingSubmit,
    CodingTask,
    Connection,
    ConnectionCall,
    ConnectionChange,
    DurableRecord,
    EvalCandidate,
    EvalCase,
    EvalFullRun,
    EvalResult,
    EvalRun,
    EvalSuite,
    Finding,
    HubCall,
    HubClient,
    HubKey,
    HubMcp,
    HubMcpPerson,
    HubOAuthClient,
    HubOAuthCode,
    HubOAuthConsent,
    HubOAuthToken,
    HubRule,
    HubServer,
    HubSignIn,
    KnowledgeCapture,
    KnowledgeMemory,
    KnowledgeNote,
    KnowledgeNoteVersion,
    KnowledgeSource,
    KnowledgeSourceEntry,
    LessonEvidence,
    LessonReview,
    LevelChange,
    LogExport,
    ProjectMember,
    PromptShadow,
    PromptShadowAnswer,
    Removal,
    Run,
    RunEvent,
    SavedTemplate,
    Scope,
    Signal,
    StepRun,
    ToolChange,
    Trigger,
    Version,
    VersionShare,
    Wait,
    Workflow,
    WorkflowDraft
  }

  # The last one is an area a theme writes, which reading an import takes.
  @all [
    "admin:dashboard:automation:*",
    "admin:dashboard:agent:receipts",
    "admin:dashboard:code"
  ]
  @engine %{private: %{ash_oban?: true}}

  # A file or a bulk action a person asked for, and a capture, is read by that person only, a master
  # included.
  @personal [
    MishkaAutomation.RunExport,
    MishkaAutomation.LedgerExport,
    MishkaAutomation.LogExport,
    MishkaAutomation.KnowledgeCapture,
    MishkaAutomation.BulkWork,
    MishkaAutomation.BulkRow
  ]

  # Rows only the engine or the hub's door reads, on its own path: a person, a master too, reads none.
  @engine_read [
    MishkaAutomation.ChannelCard,
    MishkaAutomation.RefusedStreak,
    MishkaAutomation.AnswerChange,
    MishkaAutomation.StartCount,
    MishkaAutomation.GatheredEvent,
    MishkaAutomation.Arrival,
    MishkaAutomation.HubClaim,
    MishkaAutomation.SpendHold
  ]

  # Rows only the OAuth server (ash_authentication_oauth2_server) reads and writes, on its own
  # path: a person, a master too, is refused every read of them.
  @library_read [HubOAuthClient, HubOAuthCode, HubOAuthToken, HubOAuthConsent]

  @draft %{
    "meta" => %{"name" => "Every row"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "share", "name" => "Share", "mode" => "together"},
      %{"key" => "ask", "name" => "Ask"}
    ],
    "steps" => [
      %{
        "id" => "one",
        "group" => "share",
        "type" => "condition",
        "name" => "One",
        "settings" => %{"rules" => [%{"path" => "trigger.type", "op" => "not_empty"}]}
      },
      %{
        "id" => "two",
        "group" => "share",
        "type" => "condition",
        "name" => "Two",
        "settings" => %{"rules" => [%{"path" => "trigger.type", "op" => "not_empty"}]}
      },
      %{
        "id" => "ask",
        "group" => "ask",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ],
    "pipes" => [%{"from" => "share", "to" => "ask"}]
  }

  setup_all do
    context = module_sandbox()
    master = create_user_with_permissions!(["admin:dashboard:*"])
    empty = create_site!()
    stranger = create_user_with_permissions!(@all, site_id: empty.id)

    Map.merge(context, %{
      master: master,
      a: world!(),
      b: world!(),
      empty: %{site: empty, admin: stranger}
    })
  end

  defp world! do
    site = create_site!()
    admin = create_user_with_permissions!(@all, site_id: site.id)
    helper = create_user_with_permissions!(@all, site_id: site.id)

    leaver =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: site.id)

    newcomer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: site.id)

    opts = [actor: admin, tenant: site.id]

    project = create_project!(Keyword.put(opts, :name, "Shared"))
    spare = create_project!(Keyword.put(opts, :name, "Spare"))

    member =
      [project_id: project.id, user_id: helper.id]
      |> Keyword.merge(opts)
      |> Generator.project_member()
      |> Generator.generate()

    removal =
      [user_id: leaver.id, reason: "Left"]
      |> Keyword.merge(opts)
      |> Generator.removal()
      |> Generator.generate()

    workflow = published_workflow!(%{project_id: project.id, draft: @draft}, opts)
    run = start_run!(%{workflow_id: workflow.id}, opts)

    Ash.create!(
      MishkaAutomation.AnswerChange,
      %{workflow_id: workflow.id, run_id: run.id, name: "prices", step: %{}, mark: "renamed"},
      action: :began,
      tenant: site.id,
      context: @engine
    )

    drain()

    [step_run | _step_runs] = step_runs(run, opts)

    Ash.create!(
      MishkaAutomation.Effect,
      %{
        run_id: run.id,
        step_run_id: step_run.id,
        kind: step_run.type,
        key: step_run.key,
        payload: %{}
      },
      action: :write,
      tenant: site.id,
      context: @engine
    )

    {:ok, pack} = Scope.create(CheckPack, :make, %{name: "House rules"}, admin, site.id)
    check = %{check: "rule.length", options: %{path: "output", most: 60}}
    {:ok, _pack} = Scope.update(pack, :add_check, %{check: check}, admin)

    Ash.create!(
      Finding,
      %{
        mark: "a finding of #{site.id}",
        subject: "run:#{run.id}:#{step_run.step_id}",
        check: "text.alt_text",
        check_name: "Every image has alt text",
        verdict: :fail,
        said: "Image has no alt text",
        workflow_id: workflow.id,
        run_id: run.id,
        last_run_id: run.id,
        step_id: step_run.step_id
      },
      action: :note,
      tenant: site.id,
      context: @engine
    )

    Ash.create!(
      MishkaAutomation.StepCheck,
      %{
        run_id: run.id,
        step_run_id: step_run.id,
        step_id: step_run.step_id,
        place: 1,
        check: "rule.length",
        check_version: "1",
        when_fails: :hold,
        status: :pass,
        reason: "It holds 5 letters."
      },
      action: :write,
      tenant: site.id,
      context: @engine
    )

    Ash.create!(
      MishkaAutomation.MemoryStat,
      %{
        workflow_id: workflow.id,
        node: Atom.to_string(node()),
        minute: DateTime.utc_now() |> DateTime.truncate(:second) |> Map.put(:second, 0),
        started: 3,
        ok: 2,
        failed: 1,
        total_ms: 40
      },
      action: :write,
      tenant: site.id,
      context: @engine
    )

    [trigger] = MishkaAutomation.list_triggers!(workflow.id, opts)

    {:ok, _signal} =
      MishkaAutomation.store_refused_signal(
        %{
          source: "webhook",
          kind: "manual",
          note: "Bad signature",
          payload: %{},
          trigger_id: trigger.id,
          workflow_id: workflow.id
        },
        tenant: site.id,
        context: @engine
      )

    Ash.create!(
      MishkaAutomation.GatheredEvent,
      %{
        workflow_id: workflow.id,
        trigger_id: trigger.id,
        key: "order-1",
        payload: %{"order" => 1},
        forgotten_before: DateTime.utc_now()
      },
      action: :hear,
      tenant: site.id,
      authorize?: false
    )

    {:ok, _counted} =
      MishkaAutomation.Arrivals.count(
        %{site_id: site.id, workflow_id: workflow.id, run_id: run.id, step_id: "look"},
        %{door: "github", place: "octo-org/site", writer: "ada", thing: "12"},
        %{writer: 5, place: 30}
      )

    Ash.create!(
      MishkaAutomation.StartCount,
      %{
        workflow_id: workflow.id,
        trigger_id: trigger.id,
        minute: DateTime.utc_now() |> DateTime.truncate(:second) |> Map.put(:second, 0),
        turned_away: 3
      },
      action: :add,
      tenant: site.id,
      context: @engine
    )

    {:ok, webhook} =
      MishkaAutomation.add_trigger(
        %{workflow_id: workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        opts
      )

    {:ok, _renewed} = Scope.update(webhook, :new_secret, admin)

    {:ok, _draft} =
      MishkaAutomation.save_draft_as(
        %{workflow_id: workflow.id, name: "Before", draft: @draft},
        opts
      )

    connection =
      opts |> Keyword.put(:name, "Shop") |> Generator.connection() |> Generator.generate()

    [connection_id: connection.id, workflow_id: workflow.id, run_id: run.id, tenant: site.id]
    |> Generator.connection_call()
    |> Generator.generate()

    :ok =
      MishkaAutomation.Connection.Skips.refused(connection, %{
        workflow_id: workflow.id,
        run: run.id
      })

    sent =
      opts
      |> Keyword.merge(name: "Shop API", kind: "bearer", base_url: "https://shop.example")
      |> Generator.connection()
      |> Generator.generate()

    opts
    |> Keyword.put(:connection, to_string(sent.name))
    |> Generator.channel()
    |> Generator.generate()

    # A chat account with a room it was seen in, something it heard there, and how its connection stands.
    chat = opts |> Generator.channel_account() |> Generator.generate()

    {:ok, _socket} =
      Ash.create(
        MishkaAutomation.ChannelSocket,
        %{account_id: chat.id, state: :ready, since: DateTime.utc_now(), link_id: chat.id},
        action: :tell,
        tenant: site.id,
        context: @engine
      )

    {:ok, room} =
      Ash.create(
        MishkaAutomation.ChannelRoom,
        %{account_id: chat.id, external_id: "g7", name: "Support chat", kind: :group},
        action: :see,
        tenant: site.id,
        context: @engine
      )

    {:ok, _event} =
      Ash.create(
        MishkaAutomation.ChannelEvent,
        %{
          account_id: chat.id,
          event_id: "1",
          kind: :direct,
          text: "When do you open?",
          at: DateTime.utc_now()
        },
        action: :keep,
        tenant: site.id,
        context: @engine
      )

    {:ok, _sent} =
      MishkaAutomation.Channels.deliver(site.id, room.id, %{text: "At nine."}, "answer:1")

    # A person of the chat who linked their account, and a code that waits.
    Ash.Seed.update!(chat, %{state: :connected}, tenant: site.id)
    linked = %{account_id: chat.id, external_id: "41", name: "Lena", user_id: admin.id}

    {:ok, _linked} =
      Ash.create(MishkaAutomation.ChannelIdentity, linked,
        action: :link,
        tenant: site.id,
        context: @engine
      )

    {:ok, _code} =
      Scope.create(
        MishkaAutomation.ChannelLinkCode,
        :make,
        %{account_id: chat.id, user_id: admin.id},
        admin,
        site.id
      )

    # A model provider with its key (a connection of its own), two conformed models and a job.
    %{provider: provider, models: %{"claude-opus-5-5" => opus, "claude-sonnet-5-5" => sonnet}} =
      model_provider!("anthropic", ~w(claude-opus-5-5 claude-sonnet-5-5), opts)

    {:ok, _job} =
      MishkaAutomation.set_model_job(
        %{job: "default", model_id: opus.id, fallback_id: sonnet.id},
        opts
      )

    opts |> Generator.block_rule() |> Generator.generate()
    {:ok, _off} = MishkaAutomation.turn_step_type_off("http", "Not here", opts)

    {:ok, _line} =
      MishkaAutomation.change_tool(
        %{
          tool: "blog:post:publish",
          kind: :off,
          subject: %{name: "blog:post:publish", missing?: false, locked?: false}
        },
        opts
      )

    {:ok, _lowered} = MishkaAutomation.lower_workflow_level(workflow, 1, "Asks first", opts)

    {:ok, _capped} =
      MishkaAutomation.control_workflow_memory(
        Ash.get!(Workflow, workflow.id, tenant: site.id, authorize?: false),
        %{memory_at_once: 4, reason: "Fewer at once"},
        opts
      )

    level_card =
      MishkaAutomation.Wait
      |> Ash.Changeset.for_create(
        :open_level,
        %{workflow_id: workflow.id, title: "Go up", decision: %{}},
        tenant: site.id,
        context: @engine,
        authorize?: false
      )
      |> Ash.create!()

    {:ok, _shown} =
      Ash.create(
        MishkaAutomation.ChannelCard,
        %{wait_id: level_card.id, room_id: room.id, code_hash: "none"},
        action: :put,
        tenant: site.id,
        context: @engine
      )

    MishkaAutomation.create_alert!(
      %{name: "Errors", source: "step", level: "error", more_than: 2, within: 5},
      opts
    )

    {:ok, _usage} =
      MishkaAutomation.Spend.record(%{
        site_id: site.id,
        key: "cross-site",
        kind: :model,
        workflow_id: workflow.id,
        run_id: run.id,
        cost: "0.10"
      })

    opts |> Generator.budget() |> Generator.generate()

    :ok =
      MishkaAutomation.Spend.InFlight.hold(
        %{site_id: site.id, run_id: run.id},
        Decimal.new("0.10"),
        60_000
      )

    MishkaAutomation.Test.Receipts.install!(site.id)
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    {:ok, rule} =
      MishkaAutomation.Hub.Rules.add(admin, site.id, %{tool: "runs.start", cap: :ask})

    key = opts |> Generator.hub_key() |> Generator.generate()

    MishkaAutomation.Hub.Call.log(
      %MishkaAutomation.Hub.Caller{
        user: admin,
        site_id: site.id,
        client_id: key.id,
        client_name: key.name,
        group: key.group
      },
      "automation:workflows:list",
      :ok,
      %{}
    )

    %{client: oauth_client} =
      MishkaAutomation.Test.Hub.oauth_sign_in!(admin, site.id, "dev")

    agent =
      HubClient
      |> Ash.Changeset.for_create(
        :sign_in,
        %{
          name: "Agent",
          group: "dev",
          read_only: true,
          sign_in: Ash.UUIDv7.generate(),
          oauth_client: oauth_client.id,
          user_id: admin.id,
          made_by_id: admin.id
        },
        tenant: site.id,
        authorize?: false
      )
      |> Ash.create!()

    # A live skill with a file beside its SKILL.md, its use by the run's step, and one turn of an
    # agent step.
    skill =
      %{
        files: [
          %{
            path: "SKILL.md",
            text:
              "---\nname: house-style\ndescription: How we write.\n---\nBe short. See notes.md."
          },
          %{path: "notes.md", text: "Our notes."}
        ]
      }
      |> MishkaAutomation.create_skill!(opts)
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts)

    category = MishkaAutomation.add_skill_category!("Customer care", opts)
    other_category = MishkaAutomation.add_skill_category!("Spare", opts)
    MishkaAutomation.arrange_skill_categories!(%{places: [category.id], hidden: []}, opts)

    Ash.create!(
      MishkaAutomation.SkillUse,
      %{
        skill_id: skill.id,
        skill_slug: skill.slug,
        version: 1,
        run_id: run.id,
        step_id: "one",
        workflow_id: workflow.id,
        step_key: "one"
      },
      action: :record,
      tenant: site.id,
      context: @engine
    )

    Ash.create!(
      MishkaAutomation.AgentTurn,
      %{
        key: MishkaAutomation.AgentTurn.key(run.id, "one", 1, 1),
        run_id: run.id,
        step_id: "one",
        turn: 1,
        state: :answered,
        text: "Done."
      },
      action: :save,
      tenant: site.id,
      context: @engine
    )

    # What a person asked of the assistant about the workflow.
    MishkaAutomation.AssistantMessage
    |> Ash.Changeset.for_create(
      :say,
      %{
        document_kind: "automation.workflow",
        document_id: workflow.id,
        person_id: admin.id,
        text: "Every Monday."
      },
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()

    # A keyed call's claim (`MishkaAutomation.Hub.Claims`).
    MishkaAutomation.HubClaim
    |> Ash.Changeset.for_create(
      :start,
      %{key: "call:1", tool: "a.b", user_id: admin.id, input_hash: "hash"},
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()

    server =
      HubServer
      |> Ash.Changeset.for_create(
        :add,
        %{name: "Issues", url: "http://localhost:1/mcp", auth: "oauth", prefix: "issues"},
        opts
      )
      |> Ash.create!()

    :ok =
      MishkaAutomation.Hub.Servers.OAuthSignIn.put_token(
        nil,
        admin.id,
        %AshAi.Mcp.OAuth.Token{
          access_token: "outside-token",
          token_type: "Bearer",
          expires_at: DateTime.add(DateTime.utc_now(), 3600),
          server_url: server.url,
          resource: server.url
        },
        %{site_id: site.id, server_id: server.id}
      )

    mcp =
      MishkaAutomation.Test.Hub.hub_mcp!(
        key: "shop",
        access: :people,
        tools: ["automation:workflow:list"],
        actor: admin,
        tenant: site.id
      )

    MishkaAutomation.Test.Hub.hub_mcp_person!(mcp, helper, actor: admin)

    # An agent's call waiting on the admin, about the site's workflow (`Wait :document_cards`).
    Wait
    |> Ash.Changeset.for_create(
      :open_hub,
      %{
        decision: %{
          "kind" => "approval",
          "title" => "An agent asks to use automation:workflow:update",
          "tool" => "automation:workflow:update",
          "agent" => "Claude Code",
          "about" => %{"id" => workflow.id},
          "acts_as" => admin.id,
          "answered_by" => ["user:" <> admin.id]
        },
        title: "An agent asks to use automation:workflow:update",
        asked: ["user:" <> admin.id],
        until: DateTime.add(DateTime.utc_now(), 3600, :second)
      },
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()

    # An MCP deleted (archived), so the reads of archived MCPs have a row of each site.
    [key: "gone", access: :people, tools: ["automation:workflow:list"]]
    |> Keyword.merge(actor: admin, tenant: site.id)
    |> MishkaAutomation.Test.Hub.hub_mcp!()
    |> Ash.Changeset.for_destroy(:remove, %{why: "Not used"}, opts)
    |> Ash.destroy!()

    {:ok, _site_id, receipt} =
      site.id |> MishkaAutomation.Test.Receipts.public() |> MishkaAutomation.Receipts.input()

    Ash.create!(MishkaAutomation.Receipt, receipt,
      action: :save,
      tenant: site.id,
      context: @engine
    )

    {:ok, _counted} =
      MishkaAutomation.Receipts.Counts.roll_up(
        site.id,
        DateTime.add(DateTime.utc_now(), 1, :day)
      )

    MishkaAutomation.make_run_export!(%{range: :today}, opts)
    MishkaAutomation.make_ledger_export!(%{}, opts)
    MishkaAutomation.make_log_export!(%{}, opts)

    # It is at a level under this one, so whichever job does it changes nothing.
    {:ok, _work} =
      MishkaAutomation.Bulk.start(:lower_level, [workflow.id], %{"level" => 4}, admin)

    {:ok, _saved} =
      MishkaAutomation.save_template(%{workflow_id: workflow.id, name: "Home", who: :site}, opts)

    {:ok, _featured} = MishkaAutomation.feature_template("check_addresses", opts)

    # A theme that waits for its yes, as `MishkaAutomation.Theme` holds it.
    MishkaAutomation.ThemeImport
    |> Ash.Changeset.for_create(:hold, %{from: "Another site"},
      actor: admin,
      tenant: site.id,
      authorize?: false
    )
    |> Ash.create!()

    # Knowledge: the Site memory, the project's memory its create made, a note with its version,
    # and the note's item and pieces once its index job ran.
    {:ok, site_memory} = MishkaAutomation.Knowledge.site_memory(site.id)

    note =
      MishkaAutomation.Test.Knowledge.note!(site_memory,
        title: "Shared",
        scope: :workflow,
        workflow_id: workflow.id,
        text: "Every site keeps its own notes.",
        actor: admin
      )

    MishkaAutomation.Test.Knowledge.index!(site)

    # Embeddings: a live space on the test embedder and the note's piece's vector in it.
    MishkaAutomation.Test.Knowledge.stub_embedder(site, [["notes", "keeps"]])
    MishkaAutomation.Test.Knowledge.embed!(site)

    # A search of the run's step: its log, the note's finds of the day, and what the step read.
    {:ok, reader} = MishkaAutomation.Knowledge.Reader.for_run(run, "one", admin)
    {:ok, %{hits: [_hit]}} = MishkaAutomation.Knowledge.search("site notes", reader)

    # A request to share another note with the whole site, with its card (#235), made after the
    # search so the search finds the one note.
    asks =
      MishkaAutomation.Test.Knowledge.note!(site_memory,
        title: "Asks",
        scope: :workflow,
        workflow_id: workflow.id,
        text: "A note that asks to reach the site.",
        actor: admin
      )

    {:ok, _asked} =
      Scope.create(
        MishkaAutomation.KnowledgeShareRequest,
        :ask,
        %{note_id: asks.id, to_scope: :site, why: "Every workflow needs it."},
        admin,
        site.id
      )

    # A note that waits for a person, so no read of the waiting ones is empty here.
    MishkaAutomation.Test.Knowledge.note!(site_memory,
      title: "Waits",
      scope: :site,
      text: "A person looks at it first.",
      hold: "A person looks first.",
      actor: admin
    )

    # Its item and vector too, made here so no later site's jobs make them after the rows are read.
    MishkaAutomation.Test.Knowledge.index!(site)
    MishkaAutomation.Test.Knowledge.embed!(site)

    # A capture of a file the media library does not hold: its job ran and could not read it, so
    # it keeps no note (a kept one would make the admin's notebook, which no master reads).
    MishkaAutomation.Test.Knowledge.capture!("file", %{media_id: Ash.UUID.generate()}, admin)

    # Knowledge's eval suite (#242), read as the admin and run by hand only, so no note asks a
    # run of its own: a case that expects the note, and a run with its one result.
    eval_suite = MishkaAutomation.Test.KnowledgeEval.suite!(site, admin, runs_on: :hand)

    eval_case =
      MishkaAutomation.Test.KnowledgeEval.case!(eval_suite, "notes",
        question: "site notes",
        expect: [note]
      )

    eval_run = MishkaAutomation.Test.KnowledgeEval.run!(eval_suite)

    # A suite the admin made with the examples of that one, and "Run every suite" to its end (#329).
    {:ok, made_suite} =
      Scope.create(
        EvalSuite,
        :make,
        %{subject: "knowledge.search", name: "Mine", runs_on: :hand, copy_of: eval_suite.id},
        admin,
        site.id
      )

    full_run = MishkaAutomation.Test.Evals.full_run!(site, admin)

    # A run that waits to be read for a suite (#331), offered by the suite's own source.
    eval_candidate =
      Ash.create!(
        EvalCandidate,
        %{suite_id: eval_suite.id, run_id: run.id, source: "workflow.runs", why: :run},
        action: :offer,
        tenant: site.id,
        authorize?: false
      )

    # A source that captures by itself (#238): a feed into the Site memory, added by the admin and
    # never run here, with what its run would remember of one entry it found over the day's cap
    # (its run's own write), and a folder of the media library a folder source may name.
    folder = MishkaCmsCore.Test.Factory.create_media_category!(site_id: site.id, name: "Policies")
    source = MishkaAutomation.Test.Knowledge.source!(site_memory, admin)

    Ash.create!(
      KnowledgeSourceEntry,
      %{
        source_id: source.id,
        key: "https://docs.example.com/news/1",
        title: "News",
        state: :waiting,
        seen_at: DateTime.utc_now()
      },
      action: :keep,
      tenant: site.id,
      authorize?: false
    )

    # A bot of the admin's and an item for it that wakes nothing, so no model is asked (#59).
    owner = create_user_with_permissions!(["*"], site_id: site.id)
    MishkaAutomation.Provision.install(site.id, owner)
    bot = opts |> Generator.bot() |> Generator.generate()

    [bot_id: bot.id, wake: false]
    |> Keyword.merge(opts)
    |> Generator.bot_item()
    |> Generator.generate()

    # A rule it keeps, beside the tool it is made with.
    [bot_id: bot.id] |> Keyword.merge(opts) |> Generator.bot_rule() |> Generator.generate()

    # A team that a person holds, and a talk of the bot that a person has (#58).
    team = opts |> Generator.bot_team() |> Generator.generate()

    hold =
      opts
      |> Keyword.merge(team_id: team.id, actor: owner)
      |> Generator.bot_hold()
      |> Generator.generate()

    talk =
      [bot_id: bot.id, by_id: owner.id, tenant: site.id]
      |> Generator.bot_talk()
      |> Generator.generate()

    # A runner that holds its key, sent work for the site's project.
    paired =
      Generator.generate(
        Generator.coding_machine(
          [kind: :runner, owner_id: admin.id, project_ids: [project.id]] ++ opts
        )
      )

    {:ok, hello} =
      MishkaAutomation.Coding.Machines.Hello.builder(%{
        "version" => "0.0.1",
        "agents" => ["claude_code"],
        "boxes" => []
      })

    {:ok, machine} =
      MishkaAutomation.Coding.Machines.pair_runner(
        site.id,
        "cross-site",
        paired.__metadata__.code,
        hello
      )

    # A workflow whose step names that machine, which the read of "Steps here" finds.
    step = %{
      "id" => "code",
      "type" => "agent.session",
      "name" => "Code",
      "group" => "main",
      "settings" => %{"task" => "Tidy up.", "machine" => machine.id}
    }

    asks = %{
      "id" => "asks",
      "type" => "ai.generate",
      "name" => "Asks",
      "group" => "main",
      "settings" => %{"prompt" => "Write.", "model_id" => opus.id}
    }

    holding =
      create_workflow!(
        %{
          project_id: project.id,
          draft: %{
            "meta" => %{"name" => "Holding"},
            "triggers" => [%{"type" => "manual"}],
            "groups" => [%{"key" => "main", "name" => "Main"}],
            "steps" => [step, asks]
          }
        },
        opts
      )

    # A task with no repository, handed in with a file.
    aside =
      [project_id: project.id, repository: nil]
      |> Keyword.merge(opts)
      |> Generator.coding_task()
      |> Generator.generate()

    {:ok, aside} = MishkaAutomation.Coding.Tasks.claim(machine, aside.id)
    work = %{answer: "Done", output: %{}, files: [%{name: "report.md", text: "A report"}]}
    {:ok, %{state: :done}} = MishkaAutomation.Coding.Tasks.hand_in(aside, work, "Handed in")

    # A task that machine took, with the line of it and a word for its agent.
    ready = [project_id: project.id] |> Keyword.merge(opts) |> Generator.coding_task()
    {:ok, task} = MishkaAutomation.Coding.Tasks.claim(machine, Generator.generate(ready).id)

    [task_id: task.id]
    |> Keyword.merge(opts)
    |> Generator.coding_message()
    |> Generator.generate()

    {:ok, _host} = MishkaAutomation.Coding.Workspace.allow("cdn.test", "Assets", site.id, admin)

    # A round of the checks of what its agent handed in, as the hand-in opens one.
    submit = %{
      task_id: task.id,
      machine_id: machine.id,
      attempt: task.attempt,
      round: 1,
      base: String.duplicate("a", 40)
    }

    MishkaAutomation.CodingSubmit
    |> Ash.Changeset.for_create(:open, submit, tenant: site.id, authorize?: false)
    |> Ash.create!()

    # A prompt beside the live one: this workflow asks no model, so no action starts one here.
    shadow =
      Ash.Seed.seed!(PromptShadow, %{
        site_id: site.id,
        workflow_id: workflow.id,
        version_id: Ash.get!(Workflow, workflow.id, opts).live_version_id,
        by_id: admin.id,
        step_id: "one",
        step: %{},
        mark: "one",
        number: 2,
        state: :done
      })

    # A version on a share of the runs: its own start wants a draft that differs.
    share =
      Ash.Seed.seed!(VersionShare, %{
        site_id: site.id,
        workflow_id: workflow.id,
        version_id: shadow.version_id,
        beside_id: shadow.version_id,
        by_id: admin.id,
        state: :over
      })

    Ash.create!(
      PromptShadowAnswer,
      %{shadow_id: shadow.id, run_id: run.id, live: :pass, draft: :fail},
      action: :keep,
      tenant: site.id,
      authorize?: false
    )

    # What a lesson rests on and a question to its writer (`MishkaAutomation.Learning.Writer`).
    Ash.Seed.seed!(LessonEvidence, %{
      site_id: site.id,
      note_id: note.id,
      kind: :coding,
      outside: false
    })

    Ash.Seed.seed!(LessonReview, %{site_id: site.id, project_id: project.id, kind: :coding})

    %{
      site: site,
      shadow: shadow,
      share: share,
      bot: bot,
      bot_team: team,
      bot_hold: hold,
      bot_talk: talk,
      admin: admin,
      helper: helper,
      newcomer: newcomer,
      opts: opts,
      project: project,
      spare: spare,
      level_card: level_card,
      member: member,
      removal: removal,
      workflow: workflow,
      run: run,
      api_key: key.__metadata__.token,
      sign_in: agent.sign_in,
      server: server,
      mcp: mcp,
      machine: machine,
      holding: holding,
      task: task,
      rule: rule,
      site_memory: site_memory,
      note: note,
      skill: Ash.load!(skill, :live, authorize?: false),
      category: category,
      other_category: other_category,
      eval_suite: eval_suite,
      eval_case: eval_case,
      eval_run: eval_run,
      eval_candidate: eval_candidate,
      made_suite: made_suite,
      full_run: full_run,
      folder: folder,
      source: source,
      bearer: sent,
      provider: provider,
      opus: opus,
      sonnet: sonnet
    }
    |> with_rows()
  end

  # Every row the site holds, and the ids a read or a write is given to reach them.
  defp with_rows(%{site: site} = world) do
    rows = Map.new(tenant_resources(), &{&1, rows(&1, site.id)})
    [branch | _branches] = rows[MishkaAutomation.Branch]

    ids = %{
      site_id: site.id,
      project_id: world.project.id,
      workflow_id: world.workflow.id,
      document_id: world.workflow.id,
      run_id: world.run.id,
      gate_id: branch.gate_id,
      branch_id: branch.id,
      step_run_id: hd(rows[MishkaAutomation.StepRun]).id,
      step_run_ids: Enum.map(rows[MishkaAutomation.StepRun], & &1.id),
      connection_id: hd(rows[MishkaAutomation.Connection]).id,
      slug: hd(rows[MishkaAutomation.Connection]).slug,
      draft_id: hd(rows[MishkaAutomation.WorkflowDraft]).id,
      version_id:
        Enum.find(rows[MishkaAutomation.Version], &(&1.workflow_id == world.workflow.id)).id,
      receipt_id: hd(rows[MishkaAutomation.Receipt]).receipt_id,
      receipt_ids: Enum.map(rows[MishkaAutomation.Receipt], & &1.receipt_id),
      api_key: world.api_key,
      sign_in: world.sign_in,
      key_hash: world.machine.key_hash,
      machine: world.machine.id,
      models: [world.opus.id],
      user_id: world.admin.id,
      server_ids: [world.server.id],
      memory_id: world.site_memory.id,
      note_id: world.note.id,
      note_ids: Enum.map(rows[MishkaAutomation.KnowledgeNote], & &1.id),
      item_id: hd(rows[MishkaAutomation.KnowledgeItem]).id,
      suite_id: world.eval_suite.id,
      work_id: hd(rows[MishkaAutomation.BulkWork]).id
    }

    Map.merge(world, %{rows: rows, ids: ids})
  end

  # Every resource of the domain with rows of a site, read from the domain so a new one is
  # covered here (and has to be seeded by `world!/0`) the day it is added.
  defp tenant_resources do
    for resource <- Ash.Domain.Info.resources(MishkaAutomation),
        Ash.DataLayer.data_layer(resource) == AshPostgres.DataLayer,
        Ash.Resource.Info.multitenancy_strategy(resource) == :attribute,
        do: resource
  end

  defp rows(resource, site_id),
    do: Ash.read!(resource, tenant: site_id, authorize?: false)

  defp reads(resource),
    do: resource |> Ash.Resource.Info.actions() |> Enum.filter(&(&1.type == :read))

  # The value a read is given for each argument: another site's ids, a search that matches its
  # rows, and a plain value for the rest. A required argument missing here fails the test that
  # needs it, so a new read is never skipped.
  @plain %{
    visit: 0,
    seq: 0,
    step_id: "ask",
    key: "approval",
    name: "Shop",
    type: "manual",
    step_type: "approval",
    step_types: ["approval"],
    trigger_types: ["manual"],
    every: true,
    only_mine: false,
    only_urgent: false,
    q: "Every",
    per_state: 5,
    workflow_level: 1,
    workflow_state: :paused,
    hash: "no such state",
    slugs: ["house-style"],
    places: ["support"],
    subject: "knowledge.search",
    subjects: ["knowledge.search"],
    document_kind: "automation.workflow"
  }

  defp args(resource, action, world, which) do
    for argument <- action.arguments,
        which == :all or not argument.allow_nil?,
        {:ok, value} <- [value(argument.name, resource, world)],
        into: %{},
        do: {argument.name, value}
  end

  defp value(:id, resource, world), do: {:ok, hd(world.rows[resource]).id}
  defp value(:ids, resource, world), do: {:ok, Enum.map(world.rows[resource], & &1.id)}

  defp value(:version_ids, MishkaAutomation.SkillFile, world),
    do: {:ok, Enum.map(world.rows[MishkaAutomation.SkillVersion], & &1.id)}

  defp value(:run_id, EvalResult, world), do: {:ok, world.eval_run.id}
  defp value(name, _resource, world) when is_map_key(world.ids, name), do: {:ok, world.ids[name]}
  defp value(name, _resource, _world) when is_map_key(@plain, name), do: {:ok, @plain[name]}
  defp value(_name, _resource, _world), do: :none

  defp missing(resource, action, world) do
    for argument <- action.arguments,
        not argument.allow_nil?,
        value(argument.name, resource, world) == :none,
        do: {resource, action.name, argument.name}
  end

  defp read(resource, action, args, opts) do
    query = Ash.Query.for_read(resource, action, args, opts)

    case Ash.read(query, opts) do
      {:ok, %{results: results}} -> {:ok, results}
      other -> other
    end
  end

  defp count(resource, action, args, opts),
    do: resource |> Ash.Query.for_read(action, args, opts) |> Ash.count(opts)

  test "every resource of a site has rows on both sites; a table of no site keeps to its own readers",
       ctx do
    for resource <- tenant_resources(), world <- [ctx.a, ctx.b] do
      assert world.rows[resource] != [],
             "#{inspect(resource)} has no row on a seeded site: make one in world!/0"
    end

    others =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          Ash.DataLayer.data_layer(resource) == AshPostgres.DataLayer,
          resource not in tenant_resources(),
          do: resource

    assert Enum.sort(others) ==
             Enum.sort([
               MishkaAutomation.DurableRecord,
               MishkaAutomation.HubKey,
               MishkaAutomation.ScriptSitesChange
             ]),
           "a table with no site: say here who may read it, as DurableRecord does"

    for actor <- [ctx.a.admin, ctx.master], resource <- [DurableRecord, HubKey] do
      assert {:error, %Ash.Error.Forbidden{}} = Ash.read(resource, actor: actor)
    end

    change =
      Ash.Seed.seed!(MishkaAutomation.ScriptSitesChange, %{
        language: "elixir",
        from: 0,
        to: 1,
        added: [ctx.a.site.id],
        removed: []
      })

    assert {:ok, []} = Ash.read(MishkaAutomation.ScriptSitesChange, actor: ctx.a.admin)

    assert {:ok, changes} = Ash.read(MishkaAutomation.ScriptSitesChange, actor: ctx.master)
    assert change.id in Enum.map(changes, & &1.id)
  end

  test "a site with no rows reads, searches and counts nothing of the others", ctx do
    opts = [actor: ctx.empty.admin, tenant: ctx.empty.site.id]

    for resource <- tenant_resources() do
      assert_reads_none(resource, opts)

      for action <- reads(resource), missing(resource, action, ctx.a) == [] do
        given = args(resource, action, ctx.a, :all)

        case read(resource, action.name, given, opts) do
          {:ok, found} ->
            # A category without an id is no row: one Automation ships, which every site has.
            rows = Enum.reject(found, &match?(%MishkaAutomation.SkillCategory{id: nil}, &1))
            assert rows == [], "#{inspect(resource)} #{action.name} read another site's rows"
            assert {:ok, 0} = count(resource, action.name, given, opts)

          {:error, _refused} ->
            :ok
        end
      end
    end
  end

  defp assert_reads_none(resource, opts) when resource in @library_read,
    do: assert({:error, %Ash.Error.Forbidden{}} = Ash.read(resource, opts))

  defp assert_reads_none(resource, opts) do
    assert {:ok, []} = Ash.read(resource, opts)
    assert {:ok, 0} = Ash.count(resource, opts)
  end

  test "a site given another site's ids reads, searches and counts none of its rows", ctx do
    assert [] =
             Enum.flat_map(
               tenant_resources(),
               &Enum.flat_map(reads(&1), fn action -> missing(&1, action, ctx.a) end)
             )

    # A workflow of site A names its machine and its model, so another site is kept from a real row.
    assert {:ok, [%{id: held}]} =
             read(Workflow, :holding_machine, %{machine: ctx.a.machine.id}, ctx.a.opts)

    assert held == ctx.a.holding.id

    assert {:ok, [%{id: ^held}]} =
             read(Workflow, :holding_model, %{models: [ctx.a.opus.id]}, ctx.a.opts)

    for tenant <- [ctx.b.site.id, nil],
        resource <- tenant_resources(),
        action <- reads(resource) do
      opts = [actor: ctx.b.admin, tenant: tenant]
      given = args(resource, action, ctx.a, :all)

      with {:ok, found} <- read(resource, action.name, given, opts) do
        leaked = Enum.filter(found, &(&1.site_id == ctx.a.site.id))

        assert leaked == [],
               "#{inspect(resource)} #{action.name} (tenant #{inspect(tenant)}) read another site's rows"
      end
    end
  end

  test "a card of one site waits for no one of another, its holder of all of Automation neither",
       ctx do
    card = card(ctx.a)
    ids = [card.id, ctx.a.level_card.id]

    waiting = fn person, site_id ->
      Wait
      |> Ash.Query.filter(
        id in ^ids and waits_for(person_id: ^person.id, person_site_id: ^site_id)
      )
      |> Ash.read!(action: :engine_read, authorize?: false, tenant: nil)
      |> Enum.map(& &1.id)
      |> Enum.sort()
    end

    assert waiting.(ctx.b.admin, ctx.b.site.id) == []
    assert waiting.(ctx.a.admin, ctx.a.site.id) == Enum.sort(ids)
    assert waiting.(ctx.master, nil) == Enum.sort(ids)

    waited =
      MishkaCmsCore.Accounts.User
      |> Ash.Query.filter(
        exists(
          Wait,
          id == ^card.id and
            ^MishkaAutomation.Decisions.Audience.waits_for(
              MishkaAutomation.Decisions.Audience.parent_person(),
              false,
              :all
            )
        )
      )
      |> Ash.read!(authorize?: false, tenant: nil)

    assert Enum.all?(waited, &(&1.site_id in [nil, ctx.a.site.id]))
    assert Enum.any?(waited, &(&1.id == ctx.a.admin.id))
    refute Enum.any?(waited, &(&1.id == ctx.b.admin.id))
  end

  test "a site reads its own rows; a master reads them on every site, and all at once", ctx do
    for resource <- @library_read, world <- [ctx.a, ctx.b], actor <- [world.admin, ctx.master] do
      assert {:error, %Ash.Error.Forbidden{}} =
               Ash.read(resource, actor: actor, tenant: world.site.id),
             "#{inspect(resource)}: only the OAuth server reads its rows"
    end

    for resource <- tenant_resources() -- @library_read, world <- [ctx.a, ctx.b] do
      {mine, masters} = readers(resource, keys(world.rows[resource]))

      assert {:ok, found} = Ash.read(resource, world.opts)
      assert keys(found) == mine, "#{inspect(resource)}: the site's admin reads its rows"

      assert {:ok, found} = Ash.read(resource, actor: ctx.master, tenant: world.site.id)
      assert keys(found) == masters, "#{inspect(resource)}: a master on one site"

      for action <- reads(resource), master_read?(action) do
        assert_master_reads(resource, action, world, ctx.master)
      end
    end
  end

  # What the site's admin and a master on the site read of `own`, the site's rows: all of them,
  # none of a file a person asked for (a master's), none the engine alone reads (anyone's).
  defp readers(resource, _own) when resource in @engine_read, do: {MapSet.new(), MapSet.new()}
  defp readers(resource, own) when resource in @personal, do: {own, MapSet.new()}
  defp readers(_resource, own), do: {own, own}

  # A master's get reads each row of the site by its key, the rows its site twin shows (the site's
  # rows, or `:archived` for `:master_get_archived`); a master's list on All sites holds every row
  # the site's own twin shows.
  defp assert_master_reads(resource, %{get?: true} = action, world, master) do
    rows = got(resource, action, world)
    assert rows != [], "#{inspect(resource)} #{action.name}: no row to get: make one in world!/0"

    for record <- rows do
      key = Map.take(record, Ash.Resource.Info.primary_key(resource))

      assert {:ok, _found} = Ash.get(resource, key, action: action.name, actor: master),
             "#{inspect(resource)} #{action.name}: a master cannot get a site's row"
    end
  end

  defp assert_master_reads(resource, action, world, master) do
    given = args(resource, action, world, :required)
    site_twin = site_twin(resource, action)
    assert {:ok, shown} = read(resource, site_twin, given, world.opts)
    assert {:ok, all} = read(resource, action.name, given, actor: master)

    assert MapSet.subset?(keys(shown), keys(all)),
           "#{inspect(resource)} #{action.name}: a master on All sites misses a site's rows"
  end

  defp got(resource, %{name: name}, world) do
    twin =
      name
      |> Atom.to_string()
      |> String.replace_prefix("master_get", "")
      |> String.trim_leading("_")

    case Enum.find(reads(resource), &(Atom.to_string(&1.name) == twin)) do
      nil -> world.rows[resource]
      action -> Ash.read!(resource, action: action.name, tenant: world.site.id, authorize?: false)
    end
  end

  defp keys(records) do
    MapSet.new(records, &Map.take(&1, Ash.Resource.Info.primary_key(&1.__struct__)))
  end

  defp master_read?(%{name: name, multitenancy: multitenancy}),
    do:
      multitenancy in [:bypass, :bypass_all] and
        (String.starts_with?(Atom.to_string(name), "master_") or name == :every_site)

  # The site's own read a master's read stands for: `:master_list` for `:list`, the primary read
  # when there is none.
  defp site_twin(resource, %{name: name}) do
    site = name |> Atom.to_string() |> String.replace_prefix("master_", "")

    case Enum.find(reads(resource), &(Atom.to_string(&1.name) == site and &1.name != name)) do
      nil -> :read
      action -> action.name
    end
  end

  # The writes a person makes that name another row by its id. Each is tried by site B's admin,
  # and by a master on site B, naming a row of site A (refused) and the same row of site B (made),
  # so a refusal is known to be about the site and not about the input.
  defp linked(world), do: hd(world.rows[MishkaAutomation.ChannelIdentity])

  defp references do
    [
      {MishkaAutomation.ChannelLinkCode, [:make, :master_make],
       "makes a code for a chat account of another site",
       fn actor, home, there ->
         told = %{account_id: linked(there).account_id, user_id: home.admin.id}
         Scope.create(MishkaAutomation.ChannelLinkCode, :make, told, actor, home.site.id)
       end},
      {MishkaAutomation.ChannelLinkCode, [:make, :master_make],
       "makes a code for a person of another site",
       fn actor, home, there ->
         told = %{account_id: linked(home).account_id, user_id: there.admin.id}
         Scope.create(MishkaAutomation.ChannelLinkCode, :make, told, actor, home.site.id)
       end},
      {Bot, [:create, :master_create], "makes a bot a person of another site answers for",
       fn actor, home, there ->
         told = %{name: "Theirs", job: "Answers.", owner_id: there.admin.id}
         Scope.create(Bot, :create, told, actor, home.site.id)
       end},
      {Bot, [:create, :master_create], "makes a bot on a model of another site",
       fn actor, home, there ->
         told = %{name: "Theirs", job: "Answers.", model_id: there.opus.id}
         Scope.create(Bot, :create, told, actor, home.site.id)
       end},
      {Bot, [:edit, :master_edit], "gives a bot a second model of another site",
       fn actor, home, there ->
         told = %{model_id: home.sonnet.id, fallback_id: there.opus.id}
         Scope.update(fresh(home, Bot, home.bot.id), :edit, told, actor)
       end},
      {Bot, [:edit, :master_edit], "gives a bot a memory of another site",
       fn actor, home, there ->
         told = %{memories: [there.site_memory.id]}
         Scope.update(fresh(home, Bot, home.bot.id), :edit, told, actor)
       end},
      {Bot, [:edit, :master_edit], "gives a bot to a person of another site",
       fn actor, home, there ->
         Scope.update(fresh(home, Bot, home.bot.id), :edit, %{owner_id: there.admin.id}, actor)
       end},
      {Bot, [:edit, :master_edit], "gives a bot a model of another site",
       fn actor, home, there ->
         Scope.update(fresh(home, Bot, home.bot.id), :edit, %{model_id: there.opus.id}, actor)
       end},
      {BotItem, [:say, :master_say], "writes to a bot of another site",
       fn actor, home, there ->
         told = %{bot_id: there.bot.id, text: "Hello?", wake: false}
         Scope.create(BotItem, :say, told, actor, home.site.id)
       end},
      {Bot, [:move, :master_move], "moves a bot to a team of another site",
       fn actor, home, there ->
         Scope.update(fresh(home, Bot, home.bot.id), :move, %{team_id: there.bot_team.id}, actor)
       end},
      {MishkaAutomation.ChannelRoom, [:arrange, :master_arrange],
       "has a team of another site live in a room",
       fn actor, home, there ->
         [room | _rest] = rows(MishkaAutomation.ChannelRoom, home.site.id)
         Scope.update(room, :arrange, %{team_id: there.bot_team.id}, actor)
       end},
      {MishkaAutomation.ChannelRoom, [:arrange, :master_arrange],
       "has a bot of another site live in a room",
       fn actor, home, there ->
         [room | _rest] = rows(MishkaAutomation.ChannelRoom, home.site.id)
         Scope.update(room, :arrange, %{bot_id: there.bot.id}, actor)
       end},
      {BotItem, [:send_on, :master_send_on], "sends an item on to a team of another site",
       fn actor, home, there ->
         told = %{bot_id: home.bot.id, text: "Not our job."}
         {:ok, item} = Scope.create(BotItem, :say, told, actor, home.site.id)
         Scope.update(item, :send_on, %{team_id: there.bot_team.id}, actor)
       end},
      {BotItem, [:give, :master_give], "gives an item to a bot of another site",
       fn actor, home, there ->
         bot = fresh(home, Bot, home.bot.id)
         {:ok, _member} = Scope.update(bot, :move, %{team_id: home.bot_team.id}, actor)
         [item] = BotItem |> rows(home.site.id) |> Enum.filter(&(&1.bot_id == bot.id))
         Scope.update(item, :give, %{bot_id: there.bot_team.lead_id}, actor)
       end},
      {BotItem, [:send_on, :master_send_on], "sends an item on to a team of another site",
       fn actor, home, there ->
         [item] = BotItem |> rows(home.site.id) |> Enum.filter(&(&1.bot_id == home.bot.id))
         Scope.update(item, :send_on, %{team_id: there.bot_team.id}, actor)
       end},
      {BotTool, [:give, :master_give], "gives a tool to a bot of another site",
       fn actor, home, there ->
         told = %{bot_id: there.bot.id, name: "knowledge.ask"}
         Scope.create(BotTool, :give, told, actor, home.site.id)
       end},
      {BotRule, [:keep, :master_keep], "gives a rule to a bot of another site",
       fn actor, home, there ->
         Scope.create(BotRule, :keep, %{bot_id: there.bot.id, text: "Hi."}, actor, home.site.id)
       end},
      {BotRule, [:keep, :master_keep], "gives a rule to a team of another site",
       fn actor, home, there ->
         told = %{team_id: there.bot_team.id, text: "Hi."}
         Scope.create(BotRule, :keep, told, actor, home.site.id)
       end},
      {Bot, [:ask_up, :master_ask_up], "asks a person of another site to raise a bot",
       fn actor, home, there ->
         told = %{to_id: there.admin.id, why: "It did well."}
         Scope.update(fresh(home, Bot, home.bot.id), :ask_up, told, actor)
       end, control: false},
      {BotTeam, [:ask_up, :master_ask_up], "asks a person of another site to raise a team",
       fn actor, home, there ->
         told = %{to_id: there.admin.id, why: "It did well."}
         Scope.update(fresh(home, BotTeam, home.bot_team.id), :ask_up, told, actor)
       end, control: false},
      {BotTeam, [:create, :master_create], "makes a team in a project of another site",
       fn actor, home, there ->
         told = %{name: "Theirs", job: "Answers.", project_id: there.project.id}
         Scope.create(BotTeam, :create, told, actor, home.site.id)
       end},
      {BotTeam, [:edit, :master_edit], "gives a team to a person of another site",
       fn actor, home, there ->
         home
         |> fresh(BotTeam, home.bot_team.id)
         |> Scope.update(:edit, %{owner_id: there.admin.id}, actor)
       end},
      {BotTeam, [:archive, :master_archive], "sends a team's mail to a team of another site",
       fn actor, home, there ->
         told = %{archive_note: "Moved.", mail: :move, to_team_id: there.bot_team.id}
         made = %{name: "Old", job: "Answers.", lead_name: "Old lead"}
         {:ok, old} = Scope.create(BotTeam, :create, made, actor, home.site.id)
         Scope.archive(old, told, actor)
       end},
      {BotHold, [:hold, :master_hold], "holds a team of another site",
       fn actor, home, there ->
         Scope.create(BotHold, :hold, %{team_id: there.bot_team.id}, actor, home.site.id)
       end},
      # A master's bulk action over the workflows of several sites is All sites' own.
      {MishkaAutomation.BulkWork, [:begin], "changes many workflows of another site",
       fn actor, _home, there ->
         MishkaAutomation.Bulk.start(:pause, [there.workflow.id], %{}, actor)
       end, only: :site},
      {MishkaAutomation.BulkWork, [:undo], "takes back a bulk action of another site",
       fn actor, _home, there ->
         there.rows[MishkaAutomation.BulkWork] |> hd() |> MishkaAutomation.Bulk.undo(actor)
       end, control: false},
      {CheckPack, [:make, :master_make], "offers a pack to a project of another site",
       fn actor, home, there ->
         told = %{name: "Theirs", project_ids: [there.project.id]}
         Scope.create(CheckPack, :make, told, actor, home.site.id)
       end},
      {CheckPack, [:change, :master_change], "offers its pack to a project of another site",
       fn actor, home, there ->
         pack = hd(home.rows[CheckPack])
         Scope.update(pack, :change, %{project_ids: [there.project.id]}, actor)
       end},
      {CheckPack, [:remove_check, :master_remove_check],
       "takes a check out of another site's pack",
       fn actor, _home, there ->
         pack = hd(there.rows[CheckPack])
         [%{"id" => id}] = pack.checks
         Scope.update(pack, :remove_check, %{check_id: id}, actor)
       end, only: :site},
      {CheckPack, [:set_check, :master_set_check], "sets a check of another site's pack",
       fn actor, _home, there ->
         pack = hd(there.rows[CheckPack])
         [%{"id" => id}] = pack.checks
         told = %{check_id: id, from: :strict, reason: "Only for long texts."}
         Scope.update(pack, :set_check, told, actor)
       end, only: :site},
      # No check of the pack is of security, so its own site's question is refused too.
      {CheckPack, [:ask_check, :master_ask_check],
       "asks a second person about a check of another site's pack",
       fn actor, _home, there ->
         pack = hd(there.rows[CheckPack])
         [%{"id" => id}] = pack.checks
         Scope.update(pack, :ask_check, %{check_id: id, from: :strict, reason: "Slow."}, actor)
       end, only: :site, control: false},
      {CheckPack, [:ask_remove_check, :master_ask_remove_check],
       "asks whether a check may leave another site's pack",
       fn actor, _home, there ->
         pack = hd(there.rows[CheckPack])
         [%{"id" => id}] = pack.checks
         Scope.update(pack, :ask_remove_check, %{check_id: id, reason: "Slow."}, actor)
       end, only: :site, control: false},
      {MishkaAutomation.Skill, [:create, :master_create],
       "keeps a skill for a project of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.Skill,
           :create,
           %{
             title: "Theirs",
             category: "writing",
             files: [
               %{
                 path: "SKILL.md",
                 text: "---\nname: theirs\ndescription: How we write.\n---\nBe kind."
               }
             ],
             who: :projects,
             project_ids: [there.project.id]
           },
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.Skill, [:create, :master_create],
       "puts a skill in a category of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.Skill,
           :create,
           %{
             category: there.category.id,
             files: [
               %{path: "SKILL.md", text: "---\nname: theirs\ndescription: Any.\n---\nBe kind."}
             ]
           },
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.SkillCategory, [:destroy, :master_destroy],
       "moves the skills of a category to one of another site",
       fn actor, home, there ->
         target = there.other_category

         with :ok <- Scope.destroy(home.category, :destroy, actor, %{move_to: target.id}),
              do: {:ok, target}
       end},
      {MishkaAutomation.Skill, [:new_version, :master_new_version],
       "writes a skill's draft from another site's version",
       fn actor, home, there ->
         files = [
           %{
             path: "SKILL.md",
             text: "---\nname: house-style\ndescription: How we write.\n---\nBe kind."
           }
         ]

         Scope.update(
           home.skill,
           :new_version,
           %{files: files, opened: there.skill.live.id},
           actor
         )
       end},
      {ProjectMember, [:add, :master_add], "adds to a project of another site",
       fn actor, home, there ->
         Scope.create(
           ProjectMember,
           :add,
           %{project_id: there.project.id, user_id: home.newcomer.id, role: :viewer},
           actor,
           home.site.id
         )
       end},
      {ProjectMember, [:add, :master_add], "adds a person of another site",
       fn actor, home, there ->
         Scope.create(
           ProjectMember,
           :add,
           %{project_id: home.project.id, user_id: there.newcomer.id, role: :viewer},
           actor,
           home.site.id
         )
       end},
      {Removal, [:remove, :master_remove], "takes a person of another site out",
       fn actor, home, there ->
         Scope.create(
           Removal,
           :remove,
           %{user_id: there.newcomer.id, reason: "Left"},
           actor,
           home.site.id
         )
       end},
      {Workflow, [:create, :master_create], "makes a workflow in a project of another site",
       fn actor, home, there ->
         Scope.create(
           Workflow,
           :create,
           %{project_id: there.project.id, name: "Here"},
           actor,
           home.site.id
         )
       end},
      {Workflow, [:create, :master_create], "gives a new workflow an owner of another site",
       fn actor, home, there ->
         Scope.create(
           Workflow,
           :create,
           %{project_id: home.project.id, name: "Here", owner_id: there.helper.id},
           actor,
           home.site.id
         )
       end},
      {Workflow, [:create, :master_create], "lets a person of another site answer its cards",
       fn actor, home, there ->
         Scope.create(
           Workflow,
           :create,
           %{project_id: home.project.id, name: "Here", answered_by: [there.helper.id]},
           actor,
           home.site.id
         )
       end},
      {Workflow, [:restore, :master_restore], "restores a version of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Workflow, home.workflow.id),
           :restore,
           %{version_id: there.ids.version_id},
           actor
         )
       end},
      {Workflow, [:move, :master_move], "moves into a project of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Workflow, home.workflow.id),
           :move,
           %{project_id: there.spare.id},
           actor
         )
       end},
      {Workflow, [:update_settings, :master_update_settings],
       "hands a workflow to a person of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Workflow, home.workflow.id),
           :update_settings,
           %{owner_id: there.helper.id},
           actor
         )
       end},
      {Workflow, [:update_settings, :master_update_settings],
       "has a person of another site answer the cards",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Workflow, home.workflow.id),
           :update_settings,
           %{answered_by: [there.helper.id]},
           actor
         )
       end},
      {Workflow, [:duplicate, :master_duplicate], "copies a workflow of another site",
       fn actor, home, there ->
         Scope.create(
           Workflow,
           :duplicate,
           %{workflow_id: there.workflow.id},
           actor,
           home.site.id
         )
       end},
      {Workflow, [:create_from_template, :master_create_from_template],
       "makes a workflow from a template in a project of another site",
       fn actor, home, there ->
         Scope.create(
           Workflow,
           :create_from_template,
           %{template: "check_addresses", answers: %{}, project_id: there.project.id},
           actor,
           home.site.id
         )
       end},
      {Workflow, [:ask_level, :master_ask_level],
       "asks a person of another site to raise a level",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Workflow, home.workflow.id),
           :ask_level,
           %{to_id: there.helper.id, reason: "Weeks without a wrong action."},
           actor
         )
       end, control: false},
      {Workflow, [:raise_level, :master_raise_level],
       "raises a level on a request of another site",
       fn actor, home, there ->
         workflow = fresh(home, Workflow, home.workflow.id)

         Scope.update(
           workflow,
           :raise_level,
           %{
             level: workflow.level + 1,
             until: DateTime.add(DateTime.utc_now(), 10, :day),
             request_id: there.level_card.id,
             anyway: "Tried across sites"
           },
           actor
         )
       end},
      {Run, [:start, :master_start], "starts a workflow of another site",
       fn actor, home, there ->
         Scope.create(Run, :start, %{workflow_id: there.workflow.id}, actor, home.site.id)
       end},
      {Run, [:start_from, :master_start_from], "starts again from a run of another site",
       fn actor, home, there ->
         Scope.create(Run, :start_from, %{run_id: there.run.id}, actor, home.site.id)
       end, control: false},
      {Wait, [:give, :master_give], "gives a card to a person of another site",
       fn actor, home, there ->
         Scope.update(card(home), :give, %{to_id: there.helper.id, note: "Yours"}, actor)
       end},
      {Wait, [:put_evidence, :master_put_evidence], "puts a person of another site on record",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Wait, home.level_card.id),
           :put_evidence,
           %{
             line: hd(MishkaAutomation.Workflow.Trust.person_lines()),
             text: "Seen.",
             by_id: there.helper.id
           },
           actor
         )
       end},
      {WorkflowDraft, [:save_as, :master_save_as], "saves a draft of a workflow of another site",
       fn actor, home, there ->
         Scope.create(
           WorkflowDraft,
           :save_as,
           %{workflow_id: there.workflow.id, name: "Copy", draft: @draft},
           actor,
           home.site.id
         )
       end},
      {WorkflowDraft, [:fork, :master_fork], "copies a named draft of another site",
       fn actor, home, there ->
         Scope.create(
           WorkflowDraft,
           :fork,
           %{draft_id: there.ids.draft_id, workflow_id: home.workflow.id},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.Budget, [:set, :master_set], "caps a workflow of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.Budget,
           :set,
           %{scope: :workflow, scope_id: there.workflow.id, cap: 5},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.Budget, [:set, :master_set], "caps a person of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.Budget,
           :set,
           %{scope: :person, scope_id: there.newcomer.id, cap: 5},
           actor,
           home.site.id
         )
       end},
      {Alert, [:create, :master_create], "tells a person of another site",
       fn actor, home, there ->
         Scope.create(
           Alert,
           :create,
           %{
             name: "Errors",
             source: "step",
             level: "error",
             more_than: 2,
             within: 5,
             people: [there.helper.id]
           },
           actor,
           home.site.id
         )
       end},
      {Trigger, [:add, :master_add], "adds a trigger to a workflow of another site",
       fn actor, home, there ->
         Scope.create(
           Trigger,
           :add,
           %{workflow_id: there.workflow.id, type: "signal", settings: %{"name" => "x"}},
           actor,
           home.site.id
         )
       end},
      {SavedTemplate, [:save_from_workflow, :master_save_from_workflow],
       "saves a workflow of another site as a template",
       fn actor, home, there ->
         Scope.create(
           SavedTemplate,
           :save_from_workflow,
           %{workflow_id: there.workflow.id, name: "Theirs", who: :site},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.ModelProviderKey, [:add, :master_add],
       "adds a key to a model provider of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.ModelProviderKey,
           :add,
           %{provider_id: there.provider.id, connection_id: home.bearer.id},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.ModelProviderKey, [:add, :master_add],
       "uses a connection of another site as a provider's key",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.ModelProviderKey,
           :add,
           %{provider_id: home.provider.id, connection_id: there.bearer.id},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.Model, [:add, :master_add], "adds a model to a provider of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.Model,
           :add,
           %{provider_id: there.provider.id, model_id: "claude-haiku-5-5"},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.ModelProvider, [:test, :master_test], "tests a model of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, MishkaAutomation.ModelProvider, home.provider.id),
           :test,
           %{models: [there.opus.id]},
           actor
         )
       end},
      {MishkaAutomation.ModelJob, [:set, :master_set], "gives a job a model of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.ModelJob,
           :set,
           %{job: "writing", model_id: there.opus.id},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.ModelJob, [:set, :master_set],
       "lets a job fall back to a model of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.ModelJob,
           :set,
           %{job: "writing", model_id: home.opus.id, fallback_id: there.sonnet.id},
           actor,
           home.site.id
         )
       end},
      {Connection, [:create, :master_create],
       "keeps a new connection for a project of another site",
       fn actor, home, there ->
         Scope.create(
           Connection,
           :create,
           %{
             name: "Theirs",
             kind: "api_key",
             base_url: "https://api.example",
             secret: "a-long-secret-1",
             who: :projects,
             project_ids: [there.project.id]
           },
           actor,
           home.site.id
         )
       end},
      {Connection, [:update, :master_update], "keeps a connection for a project of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, Connection, hd(home.rows[Connection]).id),
           :update,
           %{who: :projects, project_ids: [there.project.id]},
           actor
         )
       end},
      {LogExport, [:make], "exports the log of a run, a workflow or a project of another site",
       fn actor, home, there ->
         MishkaAutomation.make_log_export(
           %{run_id: there.run.id, workflow_id: there.workflow.id, project_id: there.project.id},
           Scope.opts(actor, home.site.id)
         )
       end, only: :site},
      {HubClient, [:issue, :master_issue], "makes a hub key acting as a person of another site",
       fn actor, home, there ->
         Scope.create(
           HubClient,
           :issue,
           %{name: "theirs", group: "read", user_id: there.newcomer.id, ends_in_days: 30},
           actor,
           home.site.id
         )
       end},
      {CodingMachine, [:pair, :master_pair], "pairs a machine for a project of another site",
       fn actor, home, there ->
         Scope.create(
           CodingMachine,
           :pair,
           %{name: "theirs", owner_id: home.newcomer.id, project_ids: [there.project.id]},
           actor,
           home.site.id
         )
       end},
      {CodingMachine, [:pair, :master_pair], "pairs a machine of a person of another site",
       fn actor, home, there ->
         Scope.create(
           CodingMachine,
           :pair,
           %{name: "its", owner_id: there.newcomer.id, project_ids: [home.project.id]},
           actor,
           home.site.id
         )
       end},
      {CodingTask, [:add, :master_add], "makes a coding task in a project of another site",
       fn actor, home, there ->
         Scope.create(
           CodingTask,
           :add,
           %{title: "Theirs", repository: "a/b", project_id: there.project.id},
           actor,
           home.site.id
         )
       end},
      {CodingTask, [:give], "gives a coding task to a machine of another site",
       fn actor, home, there ->
         with {:ok, ready} <- CodingTask.change(home.task, :free, %{}, actor),
              do: CodingTask.change(ready, :give, %{machine_id: there.machine.id}, actor)
       end},
      {CodingMessage, [:say], "writes to the agent of a task of another site",
       fn actor, home, there ->
         CodingMessage.say(%{id: there.task.id, site_id: home.site.id}, "Hello", actor)
       end},
      {CodingMachine, [:edit], "gives a machine to a person of another site",
       fn actor, home, there ->
         CodingMachine.change(home.machine, :edit, %{owner_id: there.newcomer.id}, actor)
       end},
      {CodingMachine, [:edit], "sends a machine the work of a project of another site",
       fn actor, home, there ->
         CodingMachine.change(home.machine, :edit, %{project_ids: [there.project.id]}, actor)
       end},
      {HubMcpPerson, [:add, :master_add], "lists a person on an MCP of another site",
       fn actor, home, there ->
         Scope.create(
           HubMcpPerson,
           :add,
           %{mcp_id: there.mcp.id, user_id: home.newcomer.id},
           actor,
           home.site.id
         )
       end},
      {HubMcpPerson, [:add, :master_add], "lists a person of another site on an MCP",
       fn actor, home, there ->
         Scope.create(
           HubMcpPerson,
           :add,
           %{mcp_id: home.mcp.id, user_id: there.newcomer.id},
           actor,
           home.site.id
         )
       end},
      {HubMcp, [:add, :master_add], "makes an MCP listing a person of another site",
       fn actor, home, there ->
         Scope.create(
           HubMcp,
           :add,
           %{
             key: "listed",
             name: "Listed",
             tools: ["workflows.read"],
             access: :people,
             people: [there.newcomer.id]
           },
           actor,
           home.site.id
         )
       end},
      {HubMcp, [:add, :master_add], "makes an MCP holding another site's outside server",
       fn actor, home, there ->
         Scope.create(
           HubMcp,
           :add,
           %{key: "outside", name: "Outside", servers: [there.server.id]},
           actor,
           home.site.id
         )
       end},
      {HubMcp, [:edit, :master_edit], "adds another site's outside server to an MCP",
       fn actor, home, there ->
         Scope.update(
           fresh(home, HubMcp, home.mcp.id),
           :edit,
           %{servers: [there.server.id]},
           actor
         )
       end},
      # The hub's door calls it as the caller on the address's site, a master included.
      {HubServer, [:call_tool], "calls a tool of another site's outside server",
       fn actor, home, there ->
         HubServer
         |> Ash.ActionInput.for_action(
           :call_tool,
           %{server_id: there.server.id, tool: "list_issues"},
           actor: actor,
           tenant: home.site.id
         )
         |> Ash.run_action()
       end},
      # A hub rule is kept in its site's own setting, so the id of another site's rule names no
      # rule of this site's list; the action has no master twin, a master names the site. Its own
      # site's rule is taken away in `Hub.KeptRulesTest`: the change refreshes the settings memory
      # after the commit, which a rolled back transaction never reaches.
      {ToolChange, [:rule], "takes away a hub rule of another site",
       fn actor, home, there ->
         ToolChange
         |> Ash.Changeset.for_create(
           :rule,
           %{kind: :rule_removed, rule_id: there.rule.id, reason: "Tried across sites"},
           actor: actor,
           tenant: home.site.id
         )
         |> Ash.create()
       end, control: false},
      {MishkaAutomation.LedgerExport, [:make],
       "exports the level history of a workflow of another site",
       fn actor, home, there ->
         MishkaAutomation.make_ledger_export(
           %{workflow_id: there.workflow.id},
           Scope.opts(actor, home.site.id)
         )
       end, only: :site},
      {KnowledgeMemory, [:create, :master_create], "makes a memory of a project of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeMemory,
           :create,
           %{name: "Theirs", kind: :project, project_id: there.project.id},
           actor,
           home.site.id
         )
       end},
      {KnowledgeNote, [:add, :master_add], "keeps a note in a memory of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeNote,
           :add,
           %{memory_id: there.site_memory.id, title: "Here", text: "Mine."},
           actor,
           home.site.id
         )
       end},
      {KnowledgeNote, [:add, :master_add], "keeps a note for a project of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeNote,
           :add,
           %{
             memory_id: home.site_memory.id,
             title: "Here",
             scope: :project,
             project_id: there.project.id,
             text: "Mine."
           },
           actor,
           home.site.id
         )
       end},
      {KnowledgeNote, [:add, :master_add], "keeps a note for a workflow of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeNote,
           :add,
           %{
             memory_id: home.site_memory.id,
             title: "Here",
             scope: :workflow,
             workflow_id: there.workflow.id,
             text: "Mine."
           },
           actor,
           home.site.id
         )
       end},
      {KnowledgeNote, [:add, :master_add], "keeps a note for a run of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeNote,
           :add,
           %{
             memory_id: home.site_memory.id,
             title: "Here",
             scope: :run,
             run_id: there.run.id,
             text: "Mine."
           },
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.KnowledgeShareRequest, [:ask, :master_ask],
       "asks to share a note of another site",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.KnowledgeShareRequest,
           :ask,
           %{note_id: there.note.id, to_scope: :site, why: "Wider"},
           actor,
           home.site.id
         )
       end},
      {MishkaAutomation.KnowledgeShareRequest, [:ask, :master_ask],
       "asks a person of another site to decide",
       fn actor, home, there ->
         Scope.create(
           MishkaAutomation.KnowledgeShareRequest,
           :ask,
           %{note_id: home.note.id, to_scope: :site, why: "Wider", decider_id: there.admin.id},
           actor,
           home.site.id
         )
       end},
      {KnowledgeNote, [:move, :master_move], "moves a note into a memory of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, KnowledgeNote, home.note.id),
           :move,
           %{memory_id: project_memory(there).id, why: "Theirs"},
           actor
         )
       end},
      {KnowledgeNote, [:place, :master_place],
       "places a captured note in a memory of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, KnowledgeNote, home.note.id),
           :place,
           %{memory_id: project_memory(there).id, workflow_id: there.workflow.id},
           actor
         )
       end, control: false},
      {KnowledgeCapture, [:start, :master_start],
       "starts a capture offering a memory of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeCapture,
           :start,
           %{source: "text", input: %{text: "Mine."}, memory_id: project_memory(there).id},
           actor,
           home.site.id
         )
       end},
      {KnowledgeCapture, [:start, :master_start],
       "starts a capture offering a workflow of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeCapture,
           :start,
           %{source: "text", input: %{text: "Mine."}, workflow_id: there.workflow.id},
           actor,
           home.site.id
         )
       end},
      {KnowledgeNote, [:add, :master_add], "keeps a note that replaces one of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeNote,
           :add,
           %{
             memory_id: home.site_memory.id,
             title: "Here",
             replaces_id: there.note.id,
             text: "Mine."
           },
           actor,
           home.site.id
         )
       end},
      {EvalSuite, [:make, :master_make],
       "makes an eval suite with the examples of one of another site",
       fn actor, home, there ->
         Scope.create(
           EvalSuite,
           :make,
           %{subject: "knowledge.search", name: "Tried", copy_of: there.eval_suite.id},
           actor,
           home.site.id
         )
       end},
      {EvalSuite, [:master_make], "makes an eval suite on another site",
       fn actor, _home, there ->
         EvalSuite
         |> Ash.Changeset.for_create(
           :master_make,
           %{site_id: there.site.id, subject: "knowledge.search", name: "Tried"},
           actor: actor
         )
         |> Ash.create()
       end, only: :site, control: false},
      # A master runs, changes and removes the suites of every site on purpose.
      {EvalSuite, [:ask], "runs an eval suite of another site",
       fn actor, _home, there ->
         Scope.update(fresh(there, EvalSuite, there.eval_suite.id), :ask, actor)
       end, only: :site},
      {EvalSuite, [:ask, :master_ask], "runs its eval suite on a case of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, EvalSuite, home.eval_suite.id),
           :ask,
           %{case_id: there.eval_case.id},
           actor
         )
       end},
      {EvalSuite, [:configure], "changes an eval suite of another site",
       fn actor, _home, there ->
         Scope.update(
           fresh(there, EvalSuite, there.eval_suite.id),
           :configure,
           %{name: "Tried"},
           actor
         )
       end, only: :site},
      {EvalSuite, [:take_check], "takes a check for an eval suite of another site",
       fn actor, _home, there ->
         Scope.update(
           fresh(there, EvalSuite, there.eval_suite.id),
           :take_check,
           %{problem: "Tried"},
           actor
         )
       end, only: :site},
      # The world's run asked no model, so its own admin cannot keep it either: `EvalsFromRunsTest` does.
      {EvalCandidate, [:keep], "makes a run of another site an example",
       fn actor, _home, there ->
         Scope.update(
           fresh(there, EvalCandidate, there.eval_candidate.id),
           :keep,
           %{mark: :good},
           actor
         )
       end, only: :site, control: false},
      {EvalCandidate, [:put_aside], "puts a run of another site aside",
       fn actor, _home, there ->
         Scope.update(
           fresh(there, EvalCandidate, there.eval_candidate.id),
           :put_aside,
           %{why: :skipped},
           actor
         )
       end, only: :site},
      {EvalSuite, [:remove], "removes an eval suite of another site",
       fn actor, _home, there ->
         case Scope.destroy(fresh(there, EvalSuite, there.made_suite.id), :remove, actor) do
           :ok -> {:ok, :removed}
           refused -> refused
         end
       end, only: :site},
      {EvalFullRun, [:master_start], "runs every eval suite of another site",
       fn actor, _home, there ->
         EvalFullRun
         |> Ash.Changeset.for_create(:master_start, %{site_id: there.site.id}, actor: actor)
         |> Ash.create()
       end, only: :site, control: false},
      {EvalFullRun, [:try_model, :master_try_model],
       "tries a model on the eval suites of another site",
       fn actor, home, there ->
         Scope.create(
           EvalFullRun,
           :try_model,
           %{suite_ids: [there.eval_suite.id], model: there.opus.id, cap: Decimal.new(1)},
           actor,
           home.site.id
         )
       end, only: :site, control: false},
      {PromptShadow, [:start, :master_start], "runs a prompt of another site in shadow",
       fn actor, home, there ->
         Scope.create(
           PromptShadow,
           :start,
           %{workflow_id: there.workflow.id, step_id: "one"},
           actor,
           home.site.id
         )
       end, only: :site, control: false},
      {PromptShadow, [:stop, :master_stop], "stops a shadow of another site",
       fn actor, _home, there ->
         PromptShadow
         |> then(&fresh(there, &1, there.shadow.id))
         |> Ash.Seed.update!(%{state: :running})
         |> Scope.update(:stop, actor)
       end, only: :site},
      {VersionShare, [:start, :master_start],
       "lets a draft of another site take a share of the runs",
       fn actor, home, there ->
         Scope.create(
           VersionShare,
           :start,
           %{workflow_id: there.workflow.id, share: 5},
           actor,
           home.site.id
         )
       end, only: :site, control: false},
      {VersionShare, [:pass_over, :master_pass_over],
       "passes a stage of another site's draft over",
       fn actor, home, there ->
         Scope.create(
           VersionShare,
           :pass_over,
           %{workflow_id: there.workflow.id},
           actor,
           home.site.id
         )
       end, only: :site},
      {VersionShare, [:take_back, :master_take_back], "takes a version of another site back",
       fn actor, _home, there ->
         VersionShare
         |> then(&fresh(there, &1, there.share.id))
         |> Ash.Seed.update!(%{state: :running})
         |> Scope.update(:take_back, %{why: "Too loud."}, actor)
       end, only: :site},
      {EvalFullRun, [:stop], "stops the full run of another site",
       fn actor, _home, there ->
         Scope.update(running(there), :stop, actor)
       end, only: :site},
      {EvalCase, [:add, :master_add], "adds a case to an eval suite of another site",
       fn actor, home, there ->
         Scope.create(
           EvalCase,
           :add,
           %{
             suite_id: there.eval_suite.id,
             name: "Tried",
             input: %{"question" => "site notes"},
             expect: [
               MishkaAutomation.Knowledge.Eval.FoundWithin.expect([%{note_id: there.note.id}], 3)
             ]
           },
           actor,
           home.site.id
         )
       end},
      {EvalCase, [:add, :master_add], "adds an eval case that asks a memory of another site",
       fn actor, home, there ->
         Scope.create(
           EvalCase,
           :add,
           %{
             suite_id: home.eval_suite.id,
             name: "Tried",
             input: %{"question" => "site notes", "memory_id" => there.site_memory.id},
             expect: home.eval_case.expect
           },
           actor,
           home.site.id
         )
       end},
      {EvalCase, [:edit, :master_edit], "points an eval case at a memory of another site",
       fn actor, home, there ->
         Scope.update(
           fresh(home, EvalCase, home.eval_case.id),
           :edit,
           %{input: %{"question" => "site notes", "memory_id" => there.site_memory.id}},
           actor
         )
       end},
      {KnowledgeSource, [:add, :master_add],
       "adds a source whose notes go to a memory of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeSource,
           :add,
           %{
             kind: "feed",
             address: "https://docs.example.com/other-feed.xml",
             memory_id: there.site_memory.id
           },
           actor,
           home.site.id
         )
       end},
      {KnowledgeSource, [:add, :master_add], "adds a source reading a folder of another site",
       fn actor, home, there ->
         Scope.create(
           KnowledgeSource,
           :add,
           %{kind: "folder", folder_id: there.folder.id, memory_id: home.site_memory.id},
           actor,
           home.site.id
         )
       end},
      {KnowledgeSource, [:add, :master_add], "adds a source keeping a chat room of another site",
       fn actor, home, there ->
         [room | _rest] = rows(MishkaAutomation.ChannelRoom, there.site.id)
         Ash.Seed.update!(room, %{bot_id: there.bot.id}, tenant: there.site.id)

         Scope.create(
           KnowledgeSource,
           :add,
           %{kind: "chat_room", room_id: room.id, memory_id: home.site_memory.id},
           actor,
           home.site.id
         )
       end},
      # A master edits a source as a site admin does, on the site it is of (the page's one form).
      {KnowledgeSource, [:edit], "points a source at a memory of another site",
       fn actor, home, there ->
         home
         |> fresh(KnowledgeSource, home.source.id)
         |> Ash.Changeset.for_update(:edit, %{memory_id: there.site_memory.id},
           actor: actor,
           tenant: home.site.id
         )
         |> Ash.update()
       end},
      # A person's notebook is made on their own site; a master has one on each site they work in.
      {KnowledgeMemory, [:notebook], "makes a notebook of their own on another site",
       fn actor, _home, there ->
         KnowledgeMemory
         |> Ash.Changeset.for_create(:notebook, %{}, actor: actor, tenant: there.site.id)
         |> Ash.create()
       end, only: :site}
    ]
  end

  # The writes only the engine (or a job, a signal of ours) makes: a person is refused them, so
  # an id of another site never reaches them from a page, a tool or the hub.
  @engine_only [
    # A wake names its run by itself (`MishkaAutomation.Bots.Wakes`).
    {BotItem, :taken},
    # A chat, a schedule or a signal writes an item, and a talk is taken over with one (`MishkaAutomation.Bots.Mail`).
    {BotItem, :hear},
    {BotItem, :pass},
    {BotItem, :to_team},
    # A bot hands a part on (`MishkaAutomation.Bots.Handoffs`), a step of a workflow gives a team one (`Errand`).
    {BotItem, :hand_on},
    {BotItem, :for_step},
    {BotTeam, :led},
    # The level of a bot follows the workflow it runs as (`MishkaAutomation.Bots.Levels`).
    {Bot, :leveled},
    {BotTeam, :leveled},
    # The tools a bot is made with are the ones its form named (`MishkaAutomation.Resources.Changes.BotMade`).
    {BotTool, :made_with},
    {BotTalk, :take},
    {Run, :wake_bot},
    # The workflow a bot runs as is kept by the bot's own actions (`MishkaAutomation.Bots.Body`).
    {Workflow, :create_for_bot},
    {Workflow, :keep_for_bot},
    # A share of the runs makes its version and names it on its workflow (`MishkaAutomation.Learning.Share`).
    {Workflow, :set_candidate},
    {MishkaAutomation.Version, :create_candidate},
    {MishkaAutomation.Version, :go_live},
    {MishkaAutomation.ChannelRoom, :see},
    {MishkaAutomation.ChannelIdentity, :link},
    # Where a person's cards arrive, kept once they wrote to the bot alone (`MishkaAutomation.Channels.People`).
    {MishkaAutomation.ChannelIdentity, :writes_in},
    # The code a signed-in person gets with one for whoever has it.
    {MishkaAutomation.ChannelLinkCode, :through},
    {MishkaAutomation.ChannelCard, :put},
    {MishkaAutomation.ChannelEvent, :keep},
    {MishkaAutomation.ChannelSocket, :tell},
    {MishkaAutomation.ChannelDelivery, :put},
    {MishkaAutomation.ChannelEvent, :refuse},
    {MishkaAutomation.ChannelEvent, :told},
    {ProjectMember, :first},
    {Workflow, :hand_over},
    {Workflow, :skip_runs},
    {Run, :wake},
    # An example of an eval suite is run by the suite's own run (`MishkaAutomation.Evals.Trial`).
    {Run, :try_example},
    # What a source and a suite note by themselves about a run that waits to be read (#331).
    {EvalCandidate, :offer},
    {EvalCandidate, :checked},
    {EvalCase, :from_run},
    {EvalCase, :expect_more},
    {Run, :keep_memory},
    {Run, :progress},
    {StepRun, :record},
    {StepRun, :open_gate},
    {StepRun, :keep},
    {StepRun, :late},
    {StepRun, :settle},
    {StepRun, :settle_with_effects},
    {Branch, :open},
    {Branch, :wake},
    {Branch, :progress},
    {Branch, :park},
    {Branch, :finish},
    {Wait, :open},
    {Wait, :say_then},
    {Wait, :open_level},
    {Version, :create},
    {RunEvent, :write},
    {MishkaAutomation.Effect, :write},
    {MishkaAutomation.StepCheck, :write},
    # What a check found, and the answer of the second person, which a hook hears (#337).
    {Finding, :note},
    {Finding, :over},
    {Finding, :agreed},
    {CheckPack, :check_agreed},
    # The rows of a bulk action are kept by its own start.
    {MishkaAutomation.BulkRow, :add},
    {Connection, :sign},
    {ConnectionCall, :record},
    {ConnectionChange, :record},
    {LevelChange, :record},
    {MishkaAutomation.MemoryStat, :write},
    {MishkaAutomation.MemoryAction, :record},
    {MishkaAutomation.RefusedStreak, :refused},
    {MishkaAutomation.AnswerChange, :began},
    {MishkaAutomation.StartCount, :add},
    {MishkaAutomation.Arrival, :count},
    {MishkaAutomation.Arrival, :take},
    {MishkaAutomation.StartCount, :told},
    {MishkaAutomation.GatheredEvent, :hear},
    {MishkaAutomation.GatheredEvent, :gathered},
    {MishkaAutomation.GatheredEvent, :forget},
    {Trigger, :gather},
    {Trigger, :sync},
    {Trigger, :hear},
    {Trigger, :fire},
    {Trigger, :signal},
    {MishkaAutomation.TriggerChange, :record},
    {Signal, :store},
    {Signal, :refused},
    {LogExport, :build},
    {LogExport, :fail},
    {MishkaAutomation.ThemeImport, :published},
    {MishkaAutomation.ThemeImport, :undone},
    {MishkaAutomation.Receipt, :save},
    # What a call spent is the engine's (`MishkaAutomation.Spend.record/1`); its day line is
    # written only by the usage row's own write.
    {MishkaAutomation.Usage, :record},
    {MishkaAutomation.UsageDay, :add},
    # A step's use of a skill and an agent's turns are the step's own; a skill's versions are
    # written only by the skill's own actions.
    {MishkaAutomation.SkillUse, :record},
    {MishkaAutomation.AgentTurn, :save},
    # The talk with the assistant is written by it (`MishkaAutomation.AI.Assistant`), which checks
    # the person's right to the document first, and so is the hidden draft its run belongs to.
    {MishkaAutomation.AssistantMessage, :say},
    {MishkaAutomation.AssistantMessage, :answer},
    {MishkaAutomation.AssistantMessage, :landed},
    {MishkaAutomation.AssistantMessage, :stands},
    {Workflow, :create_ask},
    {MishkaAutomation.SkillVersion, :write},
    # What a call in flight may still cost is held by the budget gate alone.
    {MishkaAutomation.SpendHold, :hold},
    # An agent's row and a call's log row are the hub's own; the OAuth rows the OAuth server's.
    {HubClient, :sign_in},
    {CodingMachine, :bind},
    # Whom the agents of a runner act as is made by the site for that machine and its owner.
    {HubClient, :for_runner},
    {CodingMachine, :sign_in_as},
    # A task's lines, hints and requests are the site's and its agent's own.
    {CodingFile, :write},
    {CodingLine, :write},
    {CodingMessage, :hint},
    {CodingMessage, :sent_back},
    {CodingMessage, :ask},
    {CodingMessage, :answer},
    # A round of checks is opened by the hand-in of its agent, and made again by the task's own
    # action (`CodingTask.check_again`), which reads the task of the caller's site first.
    {CodingSubmit, :open},
    {CodingSubmit, :rerun},
    {CodingSubmit, :send_out},
    {CodingTask, :claim},
    # A step makes its own task, and a try on Evals too, each for the run's own site.
    {CodingTask, :for_step},
    {CodingTask, :for_eval},
    {HubCall, :log},
    {MishkaAutomation.HubClaim, :start},
    {MishkaAutomation.HubClaim, :wait},
    {HubOAuthCode, :create},
    {HubOAuthToken, :issue},
    {HubOAuthToken, :rotate},
    {HubOAuthConsent, :grant},
    # A kept rule is written by the rule's own change (`Changes.HubRuleChanged`); every actor is
    # refused `:keep`, so the site and the maker it names never come from a page.
    {HubRule, :keep},
    # The line that a key's switch was turned is written by the switch (`HubClient :trust_live`).
    {ToolChange, :client_live},
    # The line that a plugin's settings changed is written with the settings (`StandIns`).
    {ToolChange, :plugin_settings},
    {LevelChange, :site_rule},
    # A person's sign-in at an outside server is kept by the hub's OAuth store alone.
    {HubSignIn, :keep_token},
    {HubSignIn, :keep_pending},
    # A project's memory is made by the project's own create; a version by its note's add or edit.
    {KnowledgeMemory, :for_project},
    {KnowledgeNoteVersion, :write},
    # An item is marked by its note's own actions, and its pieces are kept by its index job.
    {MishkaAutomation.KnowledgeItem, :track},
    {MishkaAutomation.KnowledgeItem, :follow},
    {MishkaAutomation.KnowledgePiece, :keep},
    # A search keeps its own log, finds and reads (`MishkaAutomation.Knowledge.Search`).
    {MishkaAutomation.KnowledgeSearch, :log},
    {MishkaAutomation.KnowledgeRead, :keep},
    {MishkaAutomation.KnowledgeNoteDay, :count},
    # A space's vectors and its swap are its embed job's own (`MishkaAutomation.Knowledge.Embedding`).
    {MishkaAutomation.KnowledgeVector, :keep},
    {MishkaAutomation.KnowledgeSpace, :swap},
    # A capture's steps are its job's own, and where its note went is `Capture.place/4`'s.
    {KnowledgeCapture, :advance},
    {KnowledgeCapture, :placed},
    {MishkaAutomation.KnowledgePiece, :restamp},
    {MishkaAutomation.KnowledgePiece, :shared},
    # Sharing (#235): a note opens its own request and an answer keeps itself on it
    # (`Changes.KnowledgeNoteSave`, `Changes.ShareAnswered`), and moves the note and its item.
    {MishkaAutomation.KnowledgeShareRequest, :open_for},
    {MishkaAutomation.KnowledgeShareRequest, :decide},
    {KnowledgeNote, :reach},
    # A lesson is an answered card's own (`MishkaAutomation.Knowledge.Lesson`).
    {KnowledgeNote, :learn},
    {MishkaAutomation.KnowledgeItem, :restamp},
    # An eval suite asks its own runs, a run keeps itself and its results, and a source's cases
    # are kept in step by the suite's run (`MishkaAutomation.Evals.Runner`).
    {EvalSuite, :asked},
    {EvalSuite, :begun},
    {EvalSuite, :provide_workflow},
    {EvalCase, :ship},
    # A new suite brings the examples of another its maker may read (`MishkaAutomation.Evals.Made`).
    {EvalCase, :copy},
    {EvalRun, :begin},
    {EvalResult, :keep},
    # A shadow keeps what each run came to itself (`MishkaAutomation.Learning.Shadow`).
    {PromptShadowAnswer, :keep},
    # What a lesson rests on and what came of a question to its writer (`MishkaAutomation.Learning.Writer`).
    {LessonEvidence, :keep},
    {LessonReview, :open},
    {LessonReview, :finish},
    # A source's run keeps what it found of each page and captures it as the person who added
    # the source (`MishkaAutomation.Knowledge.Sources`).
    {KnowledgeSourceEntry, :keep},
    {KnowledgeCapture, :from_source},
    # The Site memory is made once, by Automation's install (`MishkaAutomation.Knowledge.site_memory/1`).
    {KnowledgeMemory, :provision}
  ]

  defp fresh(world, resource, id),
    do: Ash.get!(resource, id, tenant: world.site.id, authorize?: false)

  # The full run of `world` as one that still runs; what is written is taken back.
  defp running(world), do: Ash.Seed.update!(world.full_run, %{state: :running})

  defp project_memory(world) do
    KnowledgeMemory
    |> Ash.Query.filter(project_id == ^world.project.id)
    |> Ash.read_one!(tenant: world.site.id, authorize?: false)
  end

  defp card(world) do
    Wait
    |> Ash.Query.filter(purpose not in [:level, :hub, :share] and state == :open)
    |> Ash.read_one!(tenant: world.site.id, authorize?: false)
  end

  # Tries `fun` and takes back what it wrote, so every site keeps the rows the reads above count.
  defp tried(fun) do
    repo = Application.fetch_env!(:mishka_cms_core, :repo)

    case repo.transaction(fn -> repo.rollback({:tried, fun.()}) end) do
      {:error, {:tried, result}} -> result
      {:error, refused} -> {:error, refused}
    end
  end

  test "a site's write cannot name another site's row; a master's cannot join two sites", ctx do
    problems =
      for {resource, _actions, what, fun, given} <- Enum.map(references(), &with_defaults/1),
          actor <- actors(ctx, given),
          problem <- [
            refused(tried(fn -> fun.(actor, ctx.b, ctx.a) end), resource, what, actor),
            given[:control] != false &&
              made(tried(fn -> fun.(actor, ctx.b, ctx.b) end), resource, what, actor)
          ],
          problem not in [nil, false],
          do: problem

    assert problems == [], Enum.join(problems, "\n")
  end

  defp with_defaults({resource, actions, what, fun}), do: {resource, actions, what, fun, []}
  defp with_defaults(reference), do: reference

  defp actors(ctx, given) do
    case given[:only] do
      :site -> [ctx.b.admin]
      nil -> [ctx.b.admin, ctx.master]
    end
  end

  defp who(actor), do: if(Scope.master?(actor), do: "a master on site B", else: "site B's admin")

  defp refused({:error, _refused}, _resource, _what, _actor), do: nil

  defp refused({:ok, _made}, resource, what, actor),
    do: "#{inspect(resource)}: #{who(actor)} #{what}"

  defp made({:ok, _made}, _resource, _what, _actor), do: nil

  defp made({:error, error}, resource, what, actor),
    do:
      "#{inspect(resource)}: #{who(actor)} is refused on their own site (#{what}): #{Exception.message(Ash.Error.to_error_class(error))}"

  test "a person, a master too, is refused the engine's own writes", ctx do
    for {resource, name} <- @engine_only, actor <- [ctx.b.admin, ctx.master] do
      subject =
        case Ash.Resource.Info.action(resource, name).type do
          :update -> hd(ctx.b.rows[resource])
          _create_or_action -> resource
        end

      assert {:ok, false} = Ash.can({subject, name}, actor, tenant: ctx.b.site.id),
             "#{inspect(resource)} #{name}: #{who(actor)} may run the engine's write"
    end
  end

  # The writes of no one site: a master names any site in them on purpose (the memory sites
  # list), so a site admin is refused them and a master is the only one who may.
  @master_global [
    {MishkaAutomation.MemoryAction, :control_sites},
    {MishkaAutomation.ToolChange, :closed_sites}
  ]

  test "a site admin is refused the master's writes of no one site", ctx do
    for {resource, name} <- @master_global do
      assert {:ok, false} = Ash.can({resource, name}, ctx.b.admin, tenant: ctx.b.site.id),
             "#{inspect(resource)} #{name}: a site admin may run a master's write"

      assert {:ok, true} = Ash.can({resource, name}, ctx.master, tenant: ctx.b.site.id),
             "#{inspect(resource)} #{name}: a master is refused it"
    end
  end

  test "every write that names another row is tried here" do
    referenced =
      for {resource, actions, _what, _fun, _given} <- Enum.map(references(), &with_defaults/1),
          action <- actions,
          do: {resource, action}

    tried = MapSet.new(referenced ++ @engine_only ++ @master_global)

    untried =
      for resource <- tenant_resources(),
          action <- Ash.Resource.Info.actions(resource),
          action.type in [:create, :update, :destroy, :action],
          names_a_row?(resource, action),
          {resource, action.name} not in tried,
          do: {resource, action.name}

    assert untried == [],
           "these writes take another row's id, add each to references/0 or @engine_only: #{inspect(untried)}"
  end

  # A write names another row when it takes an id other than the site's own: an attribute or an
  # argument of a UUID type, or one whose name ends in `_id`.
  defp names_a_row?(resource, action) do
    accepted =
      for name <- Map.get(action, :accept) || [],
          attribute = Ash.Resource.Info.attribute(resource, name),
          do: {attribute.name, attribute.type}

    arguments = for argument <- action.arguments, do: {argument.name, argument.type}

    Enum.any?(accepted ++ arguments, fn {name, type} ->
      name != :site_id and
        (type in [Ash.Type.UUID, Ash.Type.UUIDv7, {:array, Ash.Type.UUID}] or
           String.ends_with?(Atom.to_string(name), "_id"))
    end)
  end
end
