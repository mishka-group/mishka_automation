# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.Generator do
  @moduledoc """
  Generators for Automation's rows (`Ash.Generator`), the way `MishkaCmsCore.Dev.Generator` and
  `MishkaBlog.Dev.Generator` make theirs: a development seed (`MishkaAutomation.Dev.Samples`,
  `MishkaAutomation.Dev.DesignSamples`, `MishkaAutomation.Dev.Seeds`) and a test build every row
  through the resource's own action, so its changes, validations, policies and notifiers run (a
  project's first publisher, a workflow's first version, a connection's sealed secret, a card's
  answer that wakes its run), never a row written around them. Hand one to `generate/1` or
  `generate_many/2`:

      generate(project(name: "Ops", actor: admin, tenant: site.id))
      workflow |> publish(note: "First version", actor: owner) |> generate()

  `opts` are the action's input, overriding the defaults, with four call options taken out of
  them: `:actor`, `:tenant` (the site's id), `:authorize?` (true when an actor is given, as a
  person's write is checked; false for a seed's or the engine's own write, which has none) and
  `:context`.

  ## Who writes

  Every write a person makes has a site action and a master twin (`MishkaAutomation.Scope`). A
  generator picks the twin its actor runs, as the admin pages do: a master (a user of no site)
  runs `:master_<action>` with no tenant, the site named in its `site_id`; anyone else runs
  `<action>` under the site's tenant. An update takes the record's own site as its tenant. An
  action no person runs (`:remind`, `:expire`, `:drop_level`, `:used`, `:record`) is the
  engine's own and has no twin.

  ## Every input an action takes is named

  One a generator leaves out is invented by `Ash.Generator` from its type (an optional one is
  sometimes left out, sometimes random), which is looser than the resource, so every attribute an
  action accepts and every argument it takes has a default here: nil where the action has its own
  answer for none (a workflow's empty draft, its maker as owner), the record's own value for an
  update that accepts attributes. A row that belongs to another (`project_id`, `user_id`,
  `workflow_id`) defaults to nil and is always given: there is no sensible project, person or
  workflow to invent. `MishkaAutomation.Dev.GeneratorNamesEveryInputTest` reads each `defaults`
  list against its action and its master twin, so an input added to an action fails there first.

  ## History no action can write

  Four kinds of rows are the engine's alone and are written only as it runs: a run
  (`MishkaAutomation.Run`, made by `:start` and moved by its jobs), its step runs
  (`MishkaAutomation.StepRun`), its journal (`MishkaAutomation.RunEvent`) and its cards
  (`MishkaAutomation.Wait`). Their dates (`inserted_at`, `at`, `finished_at`) are timestamps no
  action accepts. A seed that shows a busy week of runs therefore writes the older ones as copies
  of runs the engine made today, moved back in time (`past_run/2`, `past_step_run/2`,
  `past_event/2`, `past_card/2`): `Ash.Generator.seed_generator/2` over the engine's own record,
  so every attribute the engine wrote is carried and none is invented, written straight to the
  data layer as `Ash.Seed` writes. `seed_all/1` writes many of them a chunk at a time, one insert
  per chunk, since `Ash.Seed.seed!/1` writes one row per statement and a design-scale week is
  about a million rows.
  """

  use Ash.Generator

  alias MishkaAutomation.{
    BlockRule,
    Bot,
    BotHold,
    BotItem,
    BotRule,
    BotTalk,
    BotTeam,
    BotTool,
    Budget,
    Channel,
    ChannelAccount,
    CodingMachine,
    CodingMessage,
    CodingTask,
    Connection,
    ConnectionCall,
    HubClient,
    HubMcp,
    HubMcpPerson,
    KnowledgeMemory,
    KnowledgeNote,
    Model,
    ModelJob,
    ModelProvider,
    ModelProviderKey,
    Project,
    ProjectMember,
    Removal,
    Run,
    RunEvent,
    Scope,
    StepRun,
    Trigger,
    Usage,
    Wait,
    Workflow
  }

  @call [:actor, :tenant, :authorize?, :context]
  @engine %{private: %{ash_oban?: true}}
  @chunk 1_000

  ## People and projects

  @doc "A project (`MishkaAutomation.Project`, `:create`); its actor becomes its first publisher."
  @spec project(keyword()) :: Ash.Generator.stream_data()
  def project(opts \\ []) do
    changeset_generator(
      Project,
      twin(Project, :create, opts),
      options(opts,
        name: sequence(:automation_project_name, &"Project #{&1}"),
        description: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A bot (`MishkaAutomation.Bot`, `:create`) that searches the notes; its actor answers for it. The site has
  Automation's permissions (`MishkaAutomation.Provision.install/2`), since its account is given what its
  tools need.
  """
  @spec bot(keyword()) :: Ash.Generator.stream_data()
  def bot(opts \\ []) do
    changeset_generator(
      Bot,
      twin(Bot, :create, opts),
      options(opts,
        name: sequence(:automation_bot_name, &"Bot #{&1}"),
        job: "Answers questions from the notes.",
        words: nil,
        persona: nil,
        model_id: nil,
        fallback_id: nil,
        owner_id: nil,
        tools: ["knowledge.search"],
        level: 2,
        at_once: 1,
        wakes_a_day: 30,
        run_minutes: 10,
        guest_a_day: 20,
        room_a_day: 200,
        skills: [],
        memories: [],
        signals: [],
        schedule: nil,
        team_id: nil,
        site_id: nil
      )
    )
  end

  @doc "A team of bots (`MishkaAutomation.BotTeam`, `:create`) with a new lead and a budget of 20 dollars a month."
  @spec bot_team(keyword()) :: Ash.Generator.stream_data()
  def bot_team(opts \\ []) do
    changeset_generator(
      BotTeam,
      twin(BotTeam, :create, opts),
      options(opts,
        name: sequence(:automation_team_name, &"Team #{&1}"),
        job: "Answers questions about a release.",
        project_id: nil,
        owner_id: nil,
        level: 2,
        held_mail: :keep,
        depth: 2,
        stuck: :ask,
        quiet: :none,
        lead_id: nil,
        lead_name: sequence(:automation_team_lead, &"Lead #{&1}"),
        lead_model_id: nil,
        cap: 20,
        warn_at: 80,
        at_limit: :ask,
        from: nil,
        members: [],
        site_id: nil
      )
    )
  end

  @doc "Its actor's hold on the team `team_id` (`MishkaAutomation.BotHold`, `:hold`)."
  @spec bot_hold(keyword()) :: Ash.Generator.stream_data()
  def bot_hold(opts \\ []) do
    changeset_generator(
      BotHold,
      twin(BotHold, :hold, opts),
      options(opts, team_id: nil, note: "Until the page is fixed", site_id: nil)
    )
  end

  @doc "The tool `name` of the bot `bot_id` (`MishkaAutomation.BotTool`, `:give`), asking first unless told."
  @spec bot_tool(keyword()) :: Ash.Generator.stream_data()
  def bot_tool(opts \\ []) do
    changeset_generator(
      BotTool,
      twin(BotTool, :give, opts),
      options(opts, bot_id: nil, name: "knowledge.search", policy: :ask, why: nil, site_id: nil)
    )
  end

  @doc "A rule the bot `bot_id`, or the team `team_id`, keeps (`MishkaAutomation.BotRule`, `:keep`)."
  @spec bot_rule(keyword()) :: Ash.Generator.stream_data()
  def bot_rule(opts \\ []) do
    changeset_generator(
      BotRule,
      twin(BotRule, :keep, opts),
      options(opts,
        bot_id: nil,
        team_id: nil,
        text: sequence(:automation_bot_rule, &"Name the price with its tax, rule #{&1}."),
        site_id: nil
      )
    )
  end

  @doc "The talk `key` of the bot `bot_id` as a person has it (`MishkaAutomation.BotTalk`, `:take`), written as the engine writes it."
  @spec bot_talk(keyword()) :: Ash.Generator.stream_data()
  def bot_talk(opts \\ []) do
    changeset_generator(
      BotTalk,
      twin(BotTalk, :take, opts),
      options(opts, bot_id: nil, key: sequence(:automation_talk, &"talk-#{&1}"), by_id: nil)
    )
  end

  @doc "An item its actor writes to the bot `bot_id` (`MishkaAutomation.BotItem`, `:say`)."
  @spec bot_item(keyword()) :: Ash.Generator.stream_data()
  def bot_item(opts \\ []) do
    changeset_generator(
      BotItem,
      twin(BotItem, :say, opts),
      options(opts,
        bot_id: nil,
        text: "How long does a refund take?",
        kind: :question,
        wake: true,
        site_id: nil
      )
    )
  end

  @doc """
  A memory an admin makes (`MishkaAutomation.KnowledgeMemory`, `:create`): shared with the site
  unless `kind: :project` and a `project_id` are given. The Site memory, a project's memory and a
  notebook are made by Automation itself (`MishkaAutomation.Knowledge`).
  """
  @spec knowledge_memory(keyword()) :: Ash.Generator.stream_data()
  def knowledge_memory(opts \\ []) do
    changeset_generator(
      KnowledgeMemory,
      twin(KnowledgeMemory, :create, opts),
      options(opts,
        name: sequence(:automation_knowledge_memory_name, &"Memory #{&1}"),
        kind: :shared,
        system: "built_in",
        project_id: nil,
        holds: nil,
        writer_roles: [:editor, :publisher],
        bot_notes_wait: true,
        keep_days: nil,
        embedder: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A note kept in a memory (`MishkaAutomation.KnowledgeNote`, `:add`), with its first version:
  `memory_id` is given (or none, for a personal note, which goes to the writer's notebook); an
  article for the whole memory unless the scope and its ids are named.
  """
  @spec knowledge_note(keyword()) :: Ash.Generator.stream_data()
  def knowledge_note(opts \\ []) do
    changeset_generator(
      KnowledgeNote,
      twin(KnowledgeNote, :add, opts),
      options(opts,
        memory_id: nil,
        title: sequence(:automation_knowledge_note_title, &"Note #{&1}"),
        kind: :article,
        scope: :site,
        project_id: nil,
        workflow_id: nil,
        run_id: nil,
        step_id: nil,
        source: nil,
        summary: nil,
        tags: [],
        language: "en",
        ends_at: nil,
        replaces_id: nil,
        text: sequence(:automation_knowledge_note_text, &"What the team agreed, take #{&1}."),
        link: nil,
        again: false,
        media_id: nil,
        hold: nil,
        what_changed: nil,
        tag_line: nil,
        old_after: nil,
        reach: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A step of a note's life (`MishkaAutomation.KnowledgeNote`), or a master's twin of it by `actor`:
  `:make_old` and `:archive` with `why`, `:make_fresh` and `:bring_back` with nothing, `:move` with
  `memory_id` and `why`. One clause per action, so each names its inputs where a test reads them.
  """
  @spec knowledge_note_life(KnowledgeNote.t(), atom(), keyword()) :: Ash.Generator.stream_data()
  def knowledge_note_life(note, action, opts \\ [])

  def knowledge_note_life(%KnowledgeNote{} = note, :make_old, opts) do
    changeset_generator(
      subject(note, opts),
      twin(KnowledgeNote, :make_old, opts),
      options(opts, [why: nil], note)
    )
  end

  def knowledge_note_life(%KnowledgeNote{} = note, :archive, opts) do
    changeset_generator(
      subject(note, opts),
      twin(KnowledgeNote, :archive, opts),
      options(opts, [why: nil], note)
    )
  end

  def knowledge_note_life(%KnowledgeNote{} = note, :make_fresh, opts) do
    changeset_generator(
      subject(note, opts),
      twin(KnowledgeNote, :make_fresh, opts),
      options(opts, [], note)
    )
  end

  def knowledge_note_life(%KnowledgeNote{} = note, :bring_back, opts) do
    changeset_generator(
      subject(note, opts),
      twin(KnowledgeNote, :bring_back, opts),
      options(opts, [], note)
    )
  end

  def knowledge_note_life(%KnowledgeNote{} = note, :move, opts) do
    changeset_generator(
      subject(note, opts),
      twin(KnowledgeNote, :move, opts),
      options(opts, [memory_id: nil, why: nil], note)
    )
  end

  @doc """
  A person's role in a project (`MishkaAutomation.ProjectMember`, `:add`): `project_id` and
  `user_id` are given, the role is `:viewer` unless named, and the person may answer its cards.
  """
  @spec project_member(keyword()) :: Ash.Generator.stream_data()
  def project_member(opts \\ []) do
    changeset_generator(
      ProjectMember,
      twin(ProjectMember, :add, opts),
      options(opts,
        project_id: nil,
        user_id: nil,
        role: :viewer,
        may_answer: true,
        raise_to: nil,
        site_id: nil
      )
    )
  end

  @doc """
  `member`'s role changed (`MishkaAutomation.ProjectMember`, `:change_role`): what is not named
  stays as it is.
  """
  @spec change_role(ProjectMember.t(), keyword()) :: Ash.Generator.stream_data()
  def change_role(%ProjectMember{} = member, opts \\ []) do
    changeset_generator(
      subject(member, opts),
      twin(ProjectMember, :change_role, opts),
      options(
        opts,
        [role: member.role, may_answer: member.may_answer, raise_to: member.raise_to],
        member
      )
    )
  end

  @doc """
  A person taken out of Automation on the site (`MishkaAutomation.Removal`, `:remove`):
  `user_id` is given; their roles are kept to give back.
  """
  @spec removal(keyword()) :: Ash.Generator.stream_data()
  def removal(opts \\ []) do
    changeset_generator(
      Removal,
      twin(Removal, :remove, opts),
      options(opts, user_id: nil, reason: nil, site_id: nil)
    )
  end

  ## Workflows

  @doc """
  A workflow (`MishkaAutomation.Workflow`, `:create`) in the project `project_id`, a draft with a
  manual trigger and no steps unless a `draft` is given. Its first draft asks for a try in the
  sandbox before it is published (`sandbox_first: true`, the action's default) unless told not to.
  """
  @spec workflow(keyword()) :: Ash.Generator.stream_data()
  def workflow(opts \\ []) do
    changeset_generator(
      Workflow,
      twin(Workflow, :create, opts),
      options(opts,
        name: sequence(:automation_workflow_name, &"Workflow #{&1}"),
        project_id: nil,
        draft: nil,
        start_with: nil,
        wish: nil,
        template: nil,
        description: nil,
        level: nil,
        trigger_type: nil,
        how_often: nil,
        weekday: nil,
        at: nil,
        timezone: nil,
        cron: nil,
        event: nil,
        verify: nil,
        channel: nil,
        signal: nil,
        owner_id: nil,
        answered_by: nil,
        card_wait: nil,
        card_then: nil,
        new_project: nil,
        tell_owner: :admin,
        sandbox_first: true,
        site_id: nil
      )
    )
  end

  @doc """
  `workflow`'s draft saved (`:save_draft`): `draft` is given; with no `memory_mark` and no `run_limit_mark` it is a plain
  save, not a builder session's.
  """
  @spec save_draft(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def save_draft(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :save_draft, opts),
      options(opts, [draft: nil, stamp: nil, memory_mark: nil, run_limit_mark: nil], workflow)
    )
  end

  @doc "`workflow`'s draft published as its next version (`:publish`), with a change note."
  @spec publish(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def publish(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :publish, opts),
      options(opts, [note: nil, unchecked: false, anyway: nil, tell: false], workflow)
    )
  end

  @doc "`workflow` paused (`:pause`): it starts no run until it is resumed."
  @spec pause(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def pause(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :pause, opts),
      options(opts, [reason: nil], workflow)
    )
  end

  @doc "`workflow` archived (`:archive`)."
  @spec archive(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def archive(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :archive, opts),
      options(opts, [reason: nil], workflow)
    )
  end

  @doc "`workflow`'s level lowered (`:lower_level`): `level` and `reason` are given."
  @spec lower_level(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def lower_level(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :lower_level, opts),
      options(opts, [level: nil, reason: nil], workflow)
    )
  end

  @doc """
  A request for `workflow` to go up a level (`:ask_level`), sent to `to_id` with a `reason`: its
  card waits on Decisions.
  """
  @spec ask_level(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def ask_level(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :ask_level, opts),
      options(opts, [to_id: nil, reason: nil], workflow)
    )
  end

  @doc """
  `workflow` raised a level (`:raise_level`) until `until`, with no evidence unless given; a raise
  that answers a request to go up names it as `request_id`, and one whose gate is not on record
  needs `anyway`, why a master or the site's owner raises it anyway.
  """
  @spec raise_level(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def raise_level(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :raise_level, opts),
      options(
        opts,
        [level: nil, until: nil, reason: nil, evidence: %{}, request_id: nil, anyway: nil],
        workflow
      )
    )
  end

  @doc "A raise whose time is over dropped back (`:drop_level`, the engine's `:level_ended`)."
  @spec drop_level(Workflow.t(), keyword()) :: Ash.Generator.stream_data()
  def drop_level(%Workflow{} = workflow, opts \\ []) do
    changeset_generator(
      subject(workflow, opts),
      twin(Workflow, :drop_level, opts),
      options(opts, [], workflow)
    )
  end

  @doc """
  A trigger (`MishkaAutomation.Trigger`, `:add`) of the workflow `workflow_id`: a manual one,
  on, with repeats dropped, unless named.
  """
  @spec trigger(keyword()) :: Ash.Generator.stream_data()
  def trigger(opts \\ []) do
    changeset_generator(
      Trigger,
      twin(Trigger, :add, opts),
      options(opts,
        workflow_id: nil,
        type: "manual",
        settings: %{},
        dedupe: true,
        site_id: nil
      )
    )
  end

  ## Runs

  @doc """
  A run (`MishkaAutomation.Run`, `:start`) of the workflow `workflow_id`, started by hand with no
  input, at its main start (or the start `start_key` names): its live version, or its draft when
  `draft: true` (sandbox only).
  """
  @spec run(keyword()) :: Ash.Generator.stream_data()
  def run(opts \\ []) do
    changeset_generator(
      Run,
      twin(Run, :start, opts),
      options(opts,
        workflow_id: nil,
        input: %{},
        sandbox: false,
        stand_ins: %{},
        reason: nil,
        draft: false,
        start_key: nil,
        file_id: nil,
        ask_people: false,
        site_id: nil
      )
    )
  end

  @doc "A failed run started again from its failed step (`MishkaAutomation.Run`, `:start_from`)."
  @spec run_from(keyword()) :: Ash.Generator.stream_data()
  def run_from(opts \\ []) do
    changeset_generator(
      Run,
      twin(Run, :start_from, opts),
      options(opts, run_id: nil, site_id: nil)
    )
  end

  @doc "`run` stopped (`:cancel`), with why."
  @spec cancel(Run.t(), keyword()) :: Ash.Generator.stream_data()
  def cancel(%Run{} = run, opts \\ []) do
    changeset_generator(
      subject(run, opts),
      twin(Run, :cancel, opts),
      options(opts, [reason: nil], run)
    )
  end

  ## Cards

  @doc """
  `card` answered (`MishkaAutomation.Wait`, `:answer`): `answer` is given; a request to go up
  answered with a line of its gate missing needs `anyway`.
  """
  @spec answer(Wait.t(), keyword()) :: Ash.Generator.stream_data()
  def answer(%Wait{} = card, opts \\ []) do
    changeset_generator(
      subject(card, opts),
      twin(Wait, :answer, opts),
      options(opts, [answer: nil, anyway: nil], card)
    )
  end

  @doc "`card` given to the person `to_id` (`:give`), with a note unless none is given."
  @spec give(Wait.t(), keyword()) :: Ash.Generator.stream_data()
  def give(%Wait{} = card, opts \\ []) do
    changeset_generator(
      subject(card, opts),
      twin(Wait, :give, opts),
      options(opts, [to_id: nil, note: nil], card)
    )
  end

  @doc "A given `card` taken back (`:take_back`)."
  @spec take_back(Wait.t(), keyword()) :: Ash.Generator.stream_data()
  def take_back(%Wait{} = card, opts \\ []) do
    changeset_generator(
      subject(card, opts),
      twin(Wait, :take_back, opts),
      options(opts, [], card)
    )
  end

  @doc """
  A reminder of `card` sent (`:remind`, the engine's), at the time its `context`'s `:now` says.
  """
  @spec remind(Wait.t(), keyword()) :: Ash.Generator.stream_data()
  def remind(%Wait{} = card, opts \\ []) do
    changeset_generator(
      subject(card, opts),
      twin(Wait, :remind, opts),
      options(opts, [], card)
    )
  end

  @doc "`card` ended unanswered at its time (`:expire`, the engine's)."
  @spec expire(Wait.t(), keyword()) :: Ash.Generator.stream_data()
  def expire(%Wait{} = card, opts \\ []) do
    changeset_generator(
      subject(card, opts),
      twin(Wait, :expire, opts),
      options(opts, [], card)
    )
  end

  @doc "A line of a level request's evidence put on record (`:put_evidence`): `line` is given."
  @spec put_evidence(Wait.t(), keyword()) :: Ash.Generator.stream_data()
  def put_evidence(%Wait{} = card, opts \\ []) do
    changeset_generator(
      subject(card, opts),
      twin(Wait, :put_evidence, opts),
      options(
        opts,
        [line: nil, text: nil, at: nil, by_id: nil, link: nil, until: nil, off: false],
        card
      )
    )
  end

  ## Connections and rules

  @doc """
  A chat channel a site made (`MishkaAutomation.Channel`, `:create`): sent with POST to
  `/messages` with a body that carries the text, through the connection named in `connection`,
  which must be one of the site's that is sent. Its service honours no key unless `key_header`
  names the header it reads one from.
  """
  @spec channel(keyword()) :: Ash.Generator.stream_data()
  def channel(opts \\ []) do
    changeset_generator(
      Channel,
      twin(Channel, :create, opts),
      options(opts,
        name: sequence(:automation_channel_name, &"Channel #{&1}"),
        connection: nil,
        method: :post,
        path: "/messages",
        body: ~s({"text": "{{text}}"}),
        key_header: nil,
        note: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A chat account of a site (`MishkaAutomation.ChannelAccount`, `:connect`), at its first step on the
  chat platform `platform`, the practice chat unless another is named.
  `MishkaAutomation.Test.Chat.connect_chat!/2` takes one through all of its steps.
  """
  @spec channel_account(keyword()) :: Ash.Generator.stream_data()
  def channel_account(opts \\ []) do
    changeset_generator(
      ChannelAccount,
      twin(ChannelAccount, :connect, opts),
      options(opts, platform: "practice", site_id: nil)
    )
  end

  @doc """
  A connection (`MishkaAutomation.Connection`, `:create`): a webhook signing secret unless another
  `kind` is named, which needs no address, a secret that never ends, no check on save, and
  everyone on the site may use it unless `who` says otherwise; runs that start by themselves may
  too, with no call limit, no test after saving and the health's own warning, as the resource's
  defaults say.
  """
  @spec connection(keyword()) :: Ash.Generator.stream_data()
  def connection(opts \\ []) do
    changeset_generator(
      Connection,
      twin(Connection, :create, opts),
      options(opts,
        name: sequence(:automation_connection_name, &"Connection #{&1}"),
        description: nil,
        kind: "webhook_secret",
        options: %{},
        base_url: nil,
        secret: sequence(:automation_connection_secret, &"generated-secret-#{&1}"),
        ends_in: "never",
        check: false,
        who: :site,
        project_ids: [],
        unattended: true,
        calls_per_minute: nil,
        test_after_save: false,
        warn_days: nil,
        site_id: nil
      )
    )
  end

  @doc """
  `connection` changed (`:update`): paused or resumed with `paused`; its secret and end date
  are kept, and what is not named stays as it is.
  """
  @spec change_connection(Connection.t(), keyword()) :: Ash.Generator.stream_data()
  def change_connection(%Connection{} = connection, opts \\ []) do
    changeset_generator(
      subject(connection, opts),
      twin(Connection, :update, opts),
      options(
        opts,
        [
          name: connection.name,
          description: connection.description,
          kind: connection.kind,
          options: connection.options,
          base_url: connection.base_url,
          secret: nil,
          ends_in: "keep",
          paused: nil,
          reason: nil,
          check: false,
          who: connection.who,
          project_ids: connection.project_ids,
          unattended: connection.unattended,
          calls_per_minute: connection.calls_per_minute,
          test_after_save: connection.test_after_save,
          warn_days: connection.warn_days
        ],
        connection
      )
    )
  end

  @doc """
  `connection` used by a step (`:used`, the engine's) now, or at `at`, or `refused: true` by the
  service.
  """
  @spec used(Connection.t(), keyword()) :: Ash.Generator.stream_data()
  def used(%Connection{} = connection, opts \\ []) do
    changeset_generator(
      subject(connection, opts),
      twin(Connection, :used, opts),
      options(opts, [refused: false, at: nil], connection)
    )
  end

  @doc """
  A call made with the connection `connection_id` (`MishkaAutomation.ConnectionCall`, `:record`,
  the engine's and Test it's): a step's GET of `/` answered at once, made now, unless named.
  """
  @spec connection_call(keyword()) :: Ash.Generator.stream_data()
  def connection_call(opts \\ []) do
    changeset_generator(
      ConnectionCall,
      twin(ConnectionCall, :record, opts),
      options(opts,
        connection_id: nil,
        run_id: nil,
        workflow_id: nil,
        step_id: nil,
        by_id: nil,
        source: :step,
        method: "GET",
        path: "/",
        status: 200,
        outcome: :answered,
        ms: 120,
        message: nil,
        at: StreamData.repeatedly(&DateTime.utc_now/0)
      )
    )
  end

  @doc """
  A rule of the site's blocklist (`MishkaAutomation.BlockRule`, `:create`): `pattern` names the
  step types no workflow may run, `why` what a person reads where one was refused.
  """
  @spec block_rule(keyword()) :: Ash.Generator.stream_data()
  def block_rule(opts \\ []) do
    changeset_generator(
      BlockRule,
      twin(BlockRule, :create, opts),
      options(opts,
        pattern: sequence(:automation_block_rule, &"blocked_#{&1}.*"),
        why: "A person does this, never a workflow.",
        site_id: nil
      )
    )
  end

  ## The MCP hub

  @doc """
  An access key of the MCP hub (`MishkaAutomation.HubClient`, `:issue`; a master's
  `:master_issue` names the site and may let it change things): read only, in the group `read`,
  60 calls a minute, ending in 90 days, acting as its maker unless `user_id` names another. The
  clear key is in the record's metadata, `token`, once.
  """
  @spec hub_key(keyword()) :: Ash.Generator.stream_data()
  def hub_key(opts \\ []) do
    changeset_generator(
      HubClient,
      twin(HubClient, :issue, opts),
      options(opts,
        name: sequence(:automation_hub_key, &"key-#{&1}"),
        group: "read",
        calls_a_minute: 60,
        user_id: nil,
        ends_in_days: 90,
        read_only: true,
        list_mode: nil,
        site_id: nil
      )
    )
  end

  @doc """
  An MCP made on the hub page (`MishkaAutomation.HubMcp`, `:add`; a master's `:master_add` names
  the site): read only, for the site's staff, holding the tools named in `tools`
  (`["automation:workflow:list"]` unless given, a name that need not be a tool on the site),
  sending them on Auto:

      generate(hub_mcp(key: "shop", tools: ["blog:blog_post:read"], actor: admin, tenant: site.id))
  """
  @spec hub_mcp(keyword()) :: Ash.Generator.stream_data()
  def hub_mcp(opts \\ []) do
    changeset_generator(
      HubMcp,
      twin(HubMcp, :add, opts),
      options(opts,
        key: sequence(:automation_hub_mcp_key, &"mcp_#{&1}"),
        name: sequence(:automation_hub_mcp_name, &"MCP #{&1}"),
        summary: nil,
        tools: ["automation:workflow:list"],
        reads_only: true,
        access: :staff,
        calls_a_minute: nil,
        calls_a_minute_each: nil,
        list_mode: :auto,
        apps: [],
        tool_groups: [],
        servers: [],
        excludes: [],
        master_tools: false,
        people: [],
        why: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A machine a coding agent works on (`MishkaAutomation.CodingMachine`, `:pair`; a master's
  `:master_pair` names the site), waiting for its first call; its pairing code is in
  `__metadata__.code`. `project_ids` is needed, projects of its site:

      generate(coding_machine(kind: :runner, project_ids: [project.id], actor: admin, tenant: site.id))
  """
  @spec coding_machine(keyword()) :: Ash.Generator.stream_data()
  def coding_machine(opts \\ []) do
    changeset_generator(
      CodingMachine,
      twin(CodingMachine, :pair, opts),
      options(opts,
        name: sequence(:automation_coding_machine, &"Machine #{&1}"),
        kind: :mcp,
        owner_id: nil,
        agent: "claude_code",
        at_once: 1,
        hours: :any,
        wait_hours: 2,
        when_off: :api,
        project_ids: [],
        site_id: nil
      )
    )
  end

  @doc """
  A coding task that is ready (`MishkaAutomation.CodingTask`, `:add`; a master's `:master_add` names
  the site). `project_id` is needed, a project of its site:

      generate(coding_task(project_id: project.id, title: "Feed shows drafts", actor: admin, tenant: site.id))
  """
  @spec coding_task(keyword()) :: Ash.Generator.stream_data()
  def coding_task(opts \\ []) do
    changeset_generator(
      CodingTask,
      twin(CodingTask, :add, opts),
      options(opts,
        project_id: nil,
        connection_id: nil,
        repository: "mishka-group/shop",
        source: "written by hand",
        number: nil,
        title: sequence(:automation_coding_task, &"Task #{&1}"),
        body: nil,
        base: nil,
        agent: nil,
        runs_on: nil,
        machine_id: nil,
        level: 1,
        outside: false,
        rounds: 2,
        budget: nil,
        checks: [],
        check_options: %{},
        input: %{},
        output_shape: nil,
        site_id: nil
      )
    )
  end

  @doc """
  What a person writes to the agent that has a task (`MishkaAutomation.CodingMessage`, `:say`).
  `task_id` is needed, a task a machine holds:

      generate(coding_message(task_id: task.id, actor: admin, tenant: site.id))
  """
  @spec coding_message(keyword()) :: Ash.Generator.stream_data()
  def coding_message(opts \\ []) do
    changeset_generator(
      CodingMessage,
      twin(CodingMessage, :say, opts),
      options(opts, task_id: nil, text: "Look at the feed first.")
    )
  end

  @doc """
  A person put on an MCP's list (`MishkaAutomation.HubMcpPerson :add`), for an MCP of
  `access: :people`: `mcp_id` and `user_id` are needed, the person of the MCP's own site.
  """
  @spec hub_mcp_person(keyword()) :: Ash.Generator.stream_data()
  def hub_mcp_person(opts \\ []) do
    changeset_generator(
      HubMcpPerson,
      twin(HubMcpPerson, :add, opts),
      options(opts, mcp_id: nil, user_id: nil, site_id: nil)
    )
  end

  ## Spend

  @doc """
  One call that spent (`MishkaAutomation.Usage`, `:record`, the engine's, as
  `MishkaAutomation.Spend.record/1` writes it): a model call of today with no tokens and no
  cost, unless named. Its `key` makes it one; a key already kept writes nothing again. Its day
  line (`MishkaAutomation.UsageDay`) is kept by the write. `cost` is taken as given:
  `Spend.record/1` is what prices a call from the price list.
  """
  @spec usage(keyword()) :: Ash.Generator.stream_data()
  def usage(opts \\ []) do
    changeset_generator(
      Usage,
      twin(Usage, :record, opts),
      options(Keyword.put_new(opts, :context, @engine),
        key: sequence(:automation_usage_key, &"usage-#{&1}"),
        run_id: nil,
        step_run_id: nil,
        turn: nil,
        workflow_id: nil,
        project_id: nil,
        groups: [],
        started_by_id: nil,
        started_by_kind: nil,
        person_id: nil,
        bot_id: nil,
        team_id: nil,
        own_agent: false,
        kind: :model,
        provider: nil,
        provider_id: nil,
        model: nil,
        job: nil,
        tool: nil,
        mcp_server: nil,
        day: StreamData.repeatedly(&Date.utc_today/0),
        tokens_in: 0,
        tokens_out: 0,
        cache_read: 0,
        cache_write: 0,
        reasoning: 0,
        seconds: nil,
        cost: Decimal.new(0),
        cost_from: :provider,
        fell_back: false,
        refused: false
      )
    )
  end

  @doc """
  A budget (`MishkaAutomation.Budget`, `:set`; a master's `:master_set` names the site): the
  site's, $100 a month, warned at 80% with the cheaper model from there, unless named. Who may
  set it is the budget's own policy.
  """
  @spec budget(keyword()) :: Ash.Generator.stream_data()
  def budget(opts \\ []) do
    changeset_generator(
      Budget,
      twin(Budget, :set, opts),
      options(opts,
        scope: :site,
        scope_id: nil,
        period: :month,
        cap: Decimal.new(100),
        warn_at: 80,
        at_limit: :cheaper,
        per_run: nil,
        per_loop: nil,
        why: nil,
        site_id: nil
      )
    )
  end

  @doc "`budget` changed (`:change`): what is not named stays as it is."
  @spec change_budget(Budget.t(), keyword()) :: Ash.Generator.stream_data()
  def change_budget(%Budget{} = budget, opts \\ []) do
    changeset_generator(
      subject(budget, opts),
      twin(Budget, :change, opts),
      options(
        opts,
        [
          cap: budget.cap,
          warn_at: budget.warn_at,
          at_limit: budget.at_limit,
          per_run: budget.per_run,
          per_loop: budget.per_loop,
          why: budget.why
        ],
        budget
      )
    )
  end

  ## Models

  @doc """
  A model provider of a site (`MishkaAutomation.ModelProvider :create`): of the kind `anthropic`
  unless `kind` names another installed one, with its kind's name, wire and address. A master
  names its `site_id`.
  """
  @spec model_provider(keyword()) :: Ash.Generator.stream_data()
  def model_provider(opts \\ []) do
    changeset_generator(
      ModelProvider,
      twin(ModelProvider, :create, opts),
      options(opts,
        kind: "anthropic",
        name: nil,
        base_url: nil,
        embeds_url: nil,
        wire: nil,
        unattended: true,
        limits: %{},
        headers: %{},
        session_header: nil,
        site_id: nil
      )
    )
  end

  @doc """
  A key of a model provider (`MishkaAutomation.ModelProviderKey :add`): `provider_id` and
  `connection_id` (a connection of the kind `api_key` or `bearer`) of one site are needed.
  """
  @spec model_provider_key(keyword()) :: Ash.Generator.stream_data()
  def model_provider_key(opts \\ []) do
    changeset_generator(
      ModelProviderKey,
      twin(ModelProviderKey, :add, opts),
      options(opts,
        provider_id: nil,
        connection_id: nil,
        use: :everything,
        order: 0,
        site_id: nil
      )
    )
  end

  @doc """
  A model of a site's provider (`MishkaAutomation.Model :add`): `provider_id` is needed, and
  `model_id` one the provider's plugin lists unless `added_by_hand?`. It has not passed its
  conformance test: `conformed/1` marks it so a job may take it.
  """
  @spec model(keyword()) :: Ash.Generator.stream_data()
  def model(opts \\ []) do
    changeset_generator(
      Model,
      twin(Model, :add, opts),
      options(opts,
        provider_id: nil,
        model_id: "claude-opus-5-5",
        added_by_hand?: false,
        name: nil,
        good_at: nil,
        price_in: nil,
        price_out: nil,
        price_cache_read: nil,
        price_cache_write: nil,
        site_id: nil
      )
    )
  end

  @doc """
  The model of a site that does a job (`MishkaAutomation.ModelJob :set`): `model_id` is needed,
  `job` is `default` unless given, `fallback_id` nil (stop).
  """
  @spec model_job(keyword()) :: Ash.Generator.stream_data()
  def model_job(opts \\ []) do
    changeset_generator(
      ModelJob,
      twin(ModelJob, :set, opts),
      options(opts,
        job: "default",
        model_id: nil,
        effort: :medium,
        fallback_id: nil,
        site_id: nil
      )
    )
  end

  @doc "`model`, marked as having passed the suite Safety, as a seed or a test marks it (`MishkaAutomation.Evals.Safety`)."
  @spec safe(Model.t()) :: Model.t()
  def safe(%Model{site_id: site_id} = model) do
    model
    |> Ash.Changeset.for_update(:tried_safety, %{safety: :passed},
      authorize?: false,
      tenant: site_id
    )
    |> Ash.update!(authorize?: false)
  end

  @doc """
  `record`, a provider or a model, marked as having passed its conformance test now (`:conformed`,
  the test's own write, #263), as a seed or a test marks it: the system writes it.
  """
  @spec conformed(ModelProvider.t() | Model.t()) :: ModelProvider.t() | Model.t()
  def conformed(%{site_id: site_id} = record) do
    record
    |> Ash.Changeset.for_update(:conformed, %{}, authorize?: false, tenant: site_id)
    |> Ash.update!(authorize?: false)
  end

  ## History

  @doc """
  A copy of `run`, a run the engine made, with `changes` (its id, number, workflow, times):
  history no action can write (see the moduledoc). Written by `generate/1` or `seed_all/1`.
  """
  @spec past_run(Run.t(), map() | keyword()) :: Ash.Generator.stream_data()
  def past_run(%Run{} = run, changes), do: seed_generator(run, overrides: changes)

  @doc "A copy of the engine's step run `step_run`, with `changes`, as `past_run/2`."
  @spec past_step_run(StepRun.t(), map() | keyword()) :: Ash.Generator.stream_data()
  def past_step_run(%StepRun{} = step_run, changes),
    do: seed_generator(step_run, overrides: changes)

  @doc """
  A copy of the journal line `event`, with `changes`, as `past_run/2`: it gets the next `seq`
  of the journal when it is written.
  """
  @spec past_event(RunEvent.t(), map() | keyword()) :: Ash.Generator.stream_data()
  def past_event(%RunEvent{} = event, changes), do: seed_generator(event, overrides: changes)

  @doc "A copy of the engine's card or wait `card`, with `changes`, as `past_run/2`."
  @spec past_card(Wait.t(), map() | keyword()) :: Ash.Generator.stream_data()
  def past_card(%Wait{} = card, changes), do: seed_generator(card, overrides: changes)

  @doc """
  Writes one record drawn from each seed generator of `generators` (one resource), straight to the
  data layer as `Ash.Seed.seed!/1` writes a record: each attribute set as given (nil kept nil),
  one the database makes (a journal line's `seq`) left to it, and no action, change or notifier. They go a chunk of a thousand
  at a time, one insert per chunk (`Ash.DataLayer.bulk_create/3`). Answers how many were written.
  """
  @spec seed_all(Enumerable.t()) :: non_neg_integer()
  def seed_all(generators) do
    generators
    |> Stream.map(&Enum.at(&1, 0))
    |> Stream.chunk_every(@chunk)
    |> Enum.reduce(0, fn records, count -> count + seed_chunk(records) end)
  end

  defp seed_chunk([%resource{} | _rest] = records) do
    names =
      for attribute <- Ash.Resource.Info.attributes(resource),
          attribute.writable? or not attribute.generated?,
          do: attribute.name

    changesets = Enum.map(records, &seed_changeset(&1, resource, names))

    :ok =
      Ash.DataLayer.bulk_create(resource, changesets, %{
        batch_size: @chunk,
        return_records?: false,
        upsert?: false,
        upsert_keys: nil,
        upsert_condition: nil,
        upsert_fields: nil,
        return_skipped_upsert?: false,
        identity: nil,
        select: [],
        touch_update_defaults?: true,
        tenant: nil,
        action_select: []
      })

    length(records)
  end

  defp seed_changeset(record, resource, names) do
    attributes =
      for {key, value} <- Map.take(record, names),
          not is_struct(value, Ash.NotLoaded),
          into: %{},
          do: {key, value}

    resource
    |> Ash.Changeset.new()
    |> Ash.Changeset.force_change_attributes(attributes)
    |> Ash.Changeset.set_defaults(:create, true)
  end

  ## Options

  # The twin of `action` the actor runs (`MishkaAutomation.Scope`): a master's `:master_<action>`
  # when `resource` has one, else `action` itself (the engine's own have none).
  defp twin(resource, action, opts) do
    master = "master_#{action}"

    with true <- Scope.master?(opts[:actor]),
         %{name: name} <-
           Enum.find(Ash.Resource.Info.actions(resource), &(Atom.to_string(&1.name) == master)) do
      name
    else
      _site -> action
    end
  end

  # A record a master changes is written with no tenant, whatever read it.
  defp subject(record, opts) do
    case Scope.master?(opts[:actor]) do
      true -> Ash.Resource.put_metadata(record, :tenant, nil)
      false -> record
    end
  end

  defp options(opts, defaults, record),
    do: opts |> Keyword.put_new(:tenant, record.site_id) |> options(defaults)

  defp options(opts, defaults) do
    {call, overrides} = Keyword.split(opts, @call)
    {tenant, call} = Keyword.pop(call, :tenant)
    call = Keyword.put_new(call, :authorize?, Keyword.has_key?(call, :actor))

    case Scope.master?(call[:actor]) do
      true ->
        [defaults: defaults, overrides: Keyword.put_new(overrides, :site_id, tenant)] ++ call

      false ->
        [defaults: defaults, overrides: overrides, tenant: tenant] ++ call
    end
  end
end
