# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubTools do
  @moduledoc """
  Automation's own tools of the MCP hub, on `"hub:tools"` like any extension's
  (`MishkaAutomation.Hub.Tool`, #177): an agent works with the workflows and runs its person may
  see, each tool one existing action of `MishkaAutomation.Workflow` or `MishkaAutomation.Run`,
  run as that person on the key's site, so the actions' own policies and project roles decide.

  See:

    * `workflows.list`: the workflows of the site's people (`Workflow :list`);
    * `workflows.read`: one workflow by its `id`, with its draft;
    * `runs.read`: one run by its `id`: its state, its step and its data;
    * `runs.answer`: what a run answers whoever started it, waiting up to 25 seconds for it
      (`MishkaAutomation.Run.Agent :read_answer`, #146).

    * `receipts.read` and `receipts.recent`: what the CMS itself verified of a change, one receipt by
      its id and the latest ones (`MishkaAutomation.Receipts.Agent`, #83). They are in `read` and in
      `content` too, since the changes they speak of are the content tools'.

    * `checks.packs`, `checks.findings`, `checks.finding`, `checks.week`, `lessons.active` and `lessons.read`: what the
      checks of the site are, what they found and how each was fixed, the learning loop's numbers and one
      lesson (`MishkaAutomation.Checks.Agent`, #420), in the group `checks`. `lessons.propose` keeps a lesson that
      waits for a person; approving one, marking a finding as known and weakening a check are a
      person's alone.

  Change and run:

    * `workflows.read_graph`, `workflows.apply`, `workflows.undo` and `workflows.check`: the
      workflow builder's draft read, changed step by step (with a dry run), one change taken back
      and its problems listed, through the builder's own session, while a person has turned
      agents on for the workflow (`MishkaAutomation.Builder.Agent`, #204);
    * `workflows.step_types`: what a workflow may be built from, found by words
      (`MishkaAutomation.Builder.StepSearch`, #323);
    * `workflows.draft`: keeps a whole new draft of a workflow over the stamp the agent read, in
      the same session (`MishkaAutomation.Builder.Agent :draft`), never what runs: the live
      version changes only when a person publishes it;
    * `workflows.try`: tries a workflow's draft in the sandbox and answers what each step did
      (`MishkaAutomation.Builder.Agent :try`);
    * `workflows.dry_run`: tries a workflow's draft in the sandbox (`Run :start` with `sandbox`
      and `draft` fixed), which reaches nothing outside;
    * `runs.start`: starts a run (`Run :start`), as a bot named after the agent's client and in
      the chain of the run a call comes from (`MishkaAutomation.Resources.Changes.HubStart`).

  What a page may hold (#412), in the group `content` and in `read`:

    * `media.find`: pictures of the media library, found by words
      (`MishkaAutomation.Builder.Pictures`);
    * `components.find`: the site's components with the call that places each
      (`MishkaAutomation.Builder.PageComponents`);
    * `page.details`: the title, the description and the share picture of the open page, for the page editor's
      assistant alone (`MishkaAutomation.Builder.PageDetails`);
    * `pages.find`: the other pages and the layouts it may change beside that page, for the same assistant
      alone (`MishkaAutomation.Builder.PageList`);
    * `components.add`: a new component of the site, after a person said yes to its markup, for the same
      assistant alone (`MishkaAutomation.Builder.NewComponent`).

  Themes (#215), in the group `content`, the two reads also in `read`:

    * `themes.export`: this site's theme as one bundle (`MishkaAutomation.Theme.Agent
      :read_export`);
    * `themes.compare`: what a bundle would change here, item by item, with nothing written;
    * `themes.import`: the same check, and the bundle is held for the site, still not on it;
    * `themes.publish` and `themes.undo`: write a held import, or take a published one back, all of
      it or nothing, each after a person approved the card that names every change
      (`MishkaAutomation.Hooks.ThemeCards`, `MishkaAutomation.Hooks.HubDefaultRules`).

  Knowledge (#240), in its own group `knowledge` (`MishkaAutomation.Hooks.HubGroups`) and in
  `all`, the two reads also in `read`:

    * `knowledge.search`: the notes the person may read, best first, each with its citation
      (`MishkaAutomation.Knowledge.Agent :read_hits`, through `MishkaAutomation.Knowledge.search/3`);
    * `knowledge.ask`: the same search as numbered sources for an answer
      (`MishkaAutomation.Knowledge.Agent :read_answer`);
    * `knowledge.save`: keeps a note (`MishkaAutomation.KnowledgeNote :add`, a master's
      `:master_add`), as the memory's writers allow; with no `memory_id` it goes to the person's
      own notebook, and the answer names the memory (`memory_name`) and says whether search finds
      the note yet (`said`). A note an agent keeps waits
      for a person while the memory says so (`bot_notes_wait`,
      `MishkaAutomation.Knowledge.BeforeSave`). It is a change, so a read-only key never has it,
      and it asks first or runs alone as the Library's risk scoring and the site's policy say; while
      only its own default asks, one for the person's own notebook runs alone (`alone_when`,
      `MishkaAutomation.Knowledge.OwnCall`); an input the note's add certainly refuses (a memory not
      on the site, no text) is refused before any card opens (`MishkaAutomation.Hooks.KnowledgePrechecks`). It is the one way an
      agent keeps a note: the derived `automation:knowledge_note:add` is left out of the hub
      (`MishkaAutomation.Hooks.AgentActions`), as `automation:knowledge_source:add` is for
      `knowledge.add_source`;
    * `knowledge.add_source`: adds a source that captures by itself, a crawl, a feed or a folder
      (`MishkaAutomation.KnowledgeSource :add`, a master's `:master_add`, #238), into a memory
      the person may write; it runs on its schedule as that person. It asks a person first until
      the site sets its policy.

  The others are Automation's, so they are in `dev` and `all`, the reads also in `read`. A draft and a
  try in the sandbox run alone, a real start asks a person first, until the site sets the tool's
  policy (alone, ask first, never). Publishing a version,
  answering a card, raising a level and changing a tool's policy are a person's: their derived
  tools (`MishkaAutomation.Hooks.AgentActions`) carry the rule `:person`, so no agent runs them.
  """

  use MishkaInstaller.Event.Hook, event: "hub:tools", initial: %{priority: 10}

  alias MishkaAutomation.Builder.{Agent, PageParts}
  alias MishkaAutomation.Checks.Agent, as: ChecksAgent
  alias MishkaAutomation.Knowledge.Agent, as: KnowledgeAgent
  alias MishkaAutomation.Knowledge.OwnCall
  alias MishkaAutomation.{KnowledgeNote, KnowledgeSource, Run, ThemeImport, Workflow}
  alias MishkaAutomation.Receipts.Agent, as: ReceiptsAgent
  alias MishkaAutomation.Run.Agent, as: RunAgent
  alias MishkaAutomation.Theme.Agent, as: ThemeAgent

  @workflows ["admin:dashboard:automation:workflow", "admin:api:automation:workflow"]
  @runs @workflows ++ ["admin:dashboard:automation:run", "admin:api:automation:run"]
  @receipts ["admin:dashboard:agent:receipts", "admin:api:agent:receipts"]
  @media ["admin:dashboard:runtime:media", "admin:api:runtime:media"]
  # Who may open the page editor on one of its sections, in the admin or through the API.
  @pages [
    "admin:dashboard:code",
    "admin:dashboard:runtime:page",
    "admin:dashboard:runtime:layout",
    "admin:dashboard:runtime:error_page",
    "admin:dashboard:runtime:component",
    "admin:api:code",
    "admin:api:runtime:page",
    "admin:api:runtime:layout",
    "admin:api:runtime:error_page",
    "admin:api:runtime:component"
  ]
  # Who may write a component.
  @components [
    "admin:dashboard:runtime:component",
    "admin:api:runtime:component",
    "admin:dashboard:code",
    "admin:api:code"
  ]
  @knowledge_writers [
    "admin:dashboard:automation:knowledge:write",
    "admin:api:automation:knowledge:write"
  ]
  @knowledge [
               "admin:dashboard:automation:knowledge",
               "admin:api:automation:knowledge",
               "admin:dashboard:automation:knowledge:memory",
               "admin:api:automation:knowledge:memory",
               "admin:dashboard:automation:knowledge:share",
               "admin:api:automation:knowledge:share"
             ] ++ @knowledge_writers

  @impl true
  def call(%{tools: tools} = data) when is_list(tools),
    do: {:reply, %{data | tools: tools ++ tools()}}

  def call(data), do: {:reply, data}

  @doc "The tools this plugin adds."
  @spec tools() :: [map()]
  def tools,
    do: [
      %{
        name: "workflows.list",
        resource: Workflow,
        action: :list,
        needs: @workflows,
        summary: "The workflows you may see: their name, state, level and project."
      },
      %{
        name: "workflows.read",
        resource: Workflow,
        action: :read,
        get_by: [:id],
        needs: @workflows,
        summary:
          "One workflow by its id, with its draft: the steps a workflows.draft call changes."
      },
      %{
        name: "runs.read",
        resource: Run,
        action: :read,
        get_by: [:id],
        needs: @runs,
        summary: "One run by its id: its state, the step it is at, its input and its answer."
      },
      %{
        name: "runs.answer",
        resource: RunAgent,
        action: :read_answer,
        needs: @runs,
        summary:
          "What a run answers whoever started it: the values its Answer the caller step handed out. Give wait_seconds to wait for it; while result is running or waiting, ask again later."
      },
      %{
        name: "receipts.read",
        resource: ReceiptsAgent,
        action: :read_receipt,
        needs: @receipts,
        summary:
          "A receipt: what the CMS itself verified of a change, stage by stage, whatever the tool answered. If the status is not verified, read the stage that stopped (stopped_at) and tell the user which layer it was. Stages in pending_stages have not failed: ask again later."
      },
      %{
        name: "receipts.recent",
        resource: ReceiptsAgent,
        action: :read_recent,
        needs: @receipts,
        summary:
          "The latest receipts, newest first, by operation, status, subject_id or since: each with the first stage not verified. Read one with receipts.read for its stages."
      },
      %{
        name: "checks.packs",
        resource: ChecksAgent,
        action: :read_packs,
        group: "checks",
        needs: ChecksAgent.readers(),
        summary:
          "The packs of checks a step's work has to pass here, each check with the profile it runs from, what its no does, and how it did in the last 30 days: asked, failed the first time, repaired in the same run, found, overruled by a person."
      },
      %{
        name: "checks.findings",
        resource: ChecksAgent,
        action: :read_findings,
        group: "checks",
        needs: ChecksAgent.readers(),
        summary:
          "What the checks found, newest first, 20 at a time: state is new, known, fixed (with the round that passed), ended or all; also by check, workflow_id, run_id or words."
      },
      %{
        name: "checks.finding",
        resource: ChecksAgent,
        action: :read_finding,
        group: "checks",
        needs: ChecksAgent.readers(),
        summary:
          "One finding with what its check said in each round, so you see how it was fixed, and why a person let it through."
      },
      %{
        name: "checks.week",
        resource: ChecksAgent,
        action: :read_week,
        group: "checks",
        needs: ChecksAgent.readers(),
        summary:
          "The learning loop in numbers, this week and the week before: step runs, first tries that passed every check, refused answers, lessons and prompt versions."
      },
      %{
        name: "lessons.active",
        resource: ChecksAgent,
        action: :read_active,
        group: "checks",
        needs: ChecksAgent.readers(),
        example: %{"input" => %{"workflow_id" => "5b0e…", "step_id" => "write"}},
        summary:
          "The approved lessons whoever works at a place reads, the nearest first: of a step (workflow_id and step_id), a workflow, a repository in its project, a project, or the whole site. The same words an AI step and a coding agent are given, within the site's limit."
      },
      %{
        name: "lessons.read",
        resource: ChecksAgent,
        action: :read_lesson,
        group: "checks",
        needs: ChecksAgent.readers(),
        summary:
          "One lesson by its id: its text, state, the step it is about, what its trial on the examples found and what changed since a run reads it."
      },
      %{
        name: "lessons.propose",
        resource: ChecksAgent,
        action: :propose_lesson,
        group: "checks",
        default: :alone,
        needs: ChecksAgent.writers(),
        example: %{
          "input" => %{
            "run_id" => "5b0e…",
            "step_id" => "write",
            "text" => "Link to a page's full address. Short ones break in the newsletter.",
            "why" =>
              "Two short links failed the check of links, and the repair wrote them in full."
          }
        },
        summary:
          "Proposes a lesson for a step from what you saw in a run. It waits for a person, and no run reads it before they approve it: tell the person it waits on Checks and learning."
      },
      %{
        name: "workflows.draft",
        resource: Agent,
        action: :draft,
        default: :alone,
        needs: @workflows,
        summary:
          "Keeps a whole new draft of a workflow over the stamp you read (its draft_revision), in the builder everyone with it open sees. It never changes what runs: a person publishes it."
      },
      %{
        name: "workflows.read_graph",
        resource: Agent,
        action: :read_graph,
        needs: @workflows,
        summary:
          "A workflow's draft as the builder holds it: its groups, steps and pipes by id, its problems, its stamp and the ops workflows.apply takes."
      },
      %{
        name: "workflows.step_types",
        resource: Workflow,
        action: :read_step_types,
        needs: @workflows,
        summary:
          "The step types and the ways to start a workflow may be built from, found by words, ten a page, each with its settings' fields and what it gives a later step: read it before workflows.apply."
      },
      %{
        name: "workflows.apply",
        resource: Agent,
        action: :apply,
        default: :alone,
        needs: @workflows,
        summary:
          "Changes a workflow's draft step by step in the builder everyone with it open sees, as one undoable step, each op checked by the builder's own forms; dry_run tries it first."
      },
      %{
        name: "workflows.undo",
        resource: Agent,
        action: :undo,
        default: :alone,
        needs: @workflows,
        summary: "Takes back one of your own workflows.apply changes by its step_id."
      },
      %{
        name: "workflows.check",
        resource: Agent,
        action: :read_problems,
        needs: @workflows,
        summary:
          "What stops a workflow's draft from being published, as the builder holds it now, each problem on its step, group or pipe."
      },
      %{
        name: "workflows.dry_run",
        resource: Run,
        action: :start,
        fixed: %{"sandbox" => true, "draft" => true},
        default: :alone,
        needs: @workflows,
        summary:
          "Tries a workflow's draft in the sandbox: outside actions are only written down, unless a step is set to run for real, which may cost money. Read the run with runs.read."
      },
      %{
        name: "workflows.try",
        resource: Agent,
        action: :try,
        default: :alone,
        needs: @workflows,
        summary:
          "Tries a workflow's draft in the sandbox and waits: what each step did, wrote down instead of doing, or why it failed. Never for a draft with a step set to run for real."
      },
      %{
        name: "runs.start",
        resource: Run,
        action: :start,
        default: :ask,
        needs: @workflows,
        summary:
          "Starts a run of a workflow by its id, with its input. Get its answer with runs.answer, all of it with runs.read."
      },
      %{
        name: "knowledge.search",
        resource: KnowledgeAgent,
        action: :read_hits,
        group: "knowledge",
        needs: @knowledge,
        summary:
          "Searches the notes you may read on this site: the best hits with their passages, each citing its note, version and piece. Works with no AI key."
      },
      %{
        name: "knowledge.ask",
        resource: KnowledgeAgent,
        action: :read_answer,
        group: "knowledge",
        needs: @knowledge,
        summary:
          "Asks the notes you may read a question: the best passages as numbered sources with their citations. It asks no model, so `answer` is empty: write the answer yourself from the sources and name the number of each one you use. In a workflow, the step Answer from notes (ai.answer) writes it."
      },
      %{
        name: "knowledge.save",
        resource: KnowledgeNote,
        action: :add,
        master_action: :master_add,
        group: "knowledge",
        loads: [:memory_name, :said],
        alone_when: OwnCall,
        needs: @knowledge_writers,
        example: %{
          "input" => %{
            "title" => "Orders ship on Monday",
            "text" => "Orders placed by Friday ship on the next Monday."
          }
        },
        summary:
          "Saves a note in Knowledge, with its title, text and tags. With no memory_id it goes to your own notebook (My notebook), without asking unless a rule here asks; in a workflow it goes to its project's memory, for that workflow. To keep it in a shared memory, send memory_id from automation:knowledge_memory:read: that asks a person first. The answer names the memory (memory_name), and said tells whether search finds it yet or a person looks at it first, so tell the person."
      },
      %{
        name: "knowledge.add_source",
        resource: KnowledgeSource,
        action: :add,
        master_action: :master_add,
        default: :ask,
        group: "knowledge",
        needs: @knowledge_writers,
        summary:
          "Adds a source that captures by itself to a memory you may write: a site to crawl (kind crawl, address, depth page, near or site), a feed (kind feed, address) or a folder of the media library (kind folder, folder_id), read every hour, night or week, at most cap notes a day. It asks a person first."
      },
      %{
        name: "media.find",
        resource: PageParts,
        action: :read_pictures,
        group: "content",
        needs: @media,
        summary:
          "Finds pictures of the site's media library by words (the newest without): name, alt text, folder, size and shape. Write a picture's value, such as media:<id>, where its address goes in builder:document:apply; its address, alt text and sizes are written for you."
      },
      %{
        name: "components.find",
        resource: PageParts,
        action: :read_components,
        group: "content",
        needs: @pages,
        summary:
          "Finds components of the site by words or by name: the best three with the call that places each in builder:document:apply, its attributes and slots, and the names of the others."
      },
      %{
        name: "page.details",
        resource: PageParts,
        action: :write_details,
        default: :alone,
        only_in: :page_editor,
        group: "content",
        needs: @pages,
        summary:
          "Sets the title, the description or the share picture (media:<id>) of the page the person has open, in its draft. Send only what changes; with nothing it answers how they stand."
      },
      %{
        name: "pages.find",
        resource: PageParts,
        action: :read_pages,
        only_in: :page_editor,
        group: "content",
        needs: @pages,
        summary:
          "Finds other pages and the layouts of the site by words: title, address and the source and id to give builder:document:read and builder:document:apply. A page's menu stands in its layout."
      },
      %{
        name: "components.add",
        resource: PageParts,
        action: :add_component,
        only_in: :page_editor,
        group: "content",
        needs: @components,
        summary:
          "Makes a new component for the site from your markup and its attributes, after a person said yes to it. Only when the person asks for a component, or for a part to use again. It answers the call to insert."
      },
      %{
        name: "themes.export",
        resource: ThemeAgent,
        action: :read_export,
        group: "content",
        needs: ThemeImport.areas(),
        summary:
          "This site's theme as one bundle for another site: stylesheets, hooks, components, layouts, error page, head code, redirects, translations and pages, linked by name. No secret, id or file bytes in it; left_out says what stayed."
      },
      %{
        name: "themes.compare",
        resource: ThemeAgent,
        action: :read_compare,
        group: "content",
        needs: ThemeImport.areas(),
        summary:
          "What a bundle of themes.export would create, change or cannot write on this site, item by item. It writes nothing. A master's key gives from_site in place of the bundle: the theme is read from that site of this CMS and never passes through you."
      },
      %{
        name: "themes.import",
        resource: ThemeAgent,
        action: :bring,
        default: :alone,
        group: "content",
        needs: ThemeImport.areas(),
        summary:
          "Checks a bundle of themes.export and holds it for this site. Nothing is on the site until themes.publish, which asks a person. A master's key gives from_site in place of the bundle, to copy from another site of this CMS in one call. Send a large theme in several calls, each with the import_id of the one before."
      },
      %{
        name: "themes.publish",
        resource: ThemeAgent,
        action: :publish,
        default: :ask,
        group: "content",
        needs: ThemeImport.areas(),
        summary:
          "Writes a held import on this site, all of it or nothing. It asks a person first, on a card that names every change."
      },
      %{
        name: "themes.undo",
        resource: ThemeAgent,
        action: :undo,
        default: :ask,
        group: "content",
        needs: ThemeImport.areas(),
        summary: "Takes a published import back, all of it or nothing. It asks a person first."
      }
    ]
end
