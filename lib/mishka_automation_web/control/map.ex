# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Control.Map do
  @moduledoc """
  The Control room's live map, worked out from `MishkaAutomationWeb.Control.Page.read/2` with no
  query of its own: five columns read from left to right, what starts work, the work, who does
  it, what it uses and what guards it, as boxes joined by lines.

    * Starts from: the six kinds of trigger, each counting the workflows that start that way.
    * The work: the five projects with the most urgent workflows, each with its most urgent ones
      (failing, waiting, running first), as many as the column holds (`@rows`); a project's box
      counts all of its workflows, a "more" box opens the ones left out in the Workflows list,
      and one more opens the projects left out. It draws the same few boxes for a site of a
      thousand workflows as for one of six.
    * Done by: the engine (the runs going now and today, the step types the site may use), the
      teams of bots, pale until they are built, and the coding agents' machines
      (`MishkaAutomationWeb.Control.Machines`).
    * Uses: the site's model providers that are on (the three with the most calls today, the rest
      behind a "more" box), the skills of its Library, Knowledge (the notes runs read today), the
      servers behind the MCP hub
      (the outside servers by health, on All sites each with its site, then the CMS's own sources of tools,
      `MishkaAutomationWeb.Control.Page.hub_servers/1`), and the site's connections, by health.
    * Guarded by: the cards waiting for a person, the trust levels and the requests to go up, the
      people of the projects, the budgets, the evals (the share of the cases that pass), and the
      checks, pale until they are built.

  A line carries the state of the workflow at its left end: running, waiting for a person,
  failing, or quiet. `focus/3` lights what a focus touches: every box up and down the lines from
  the chosen ones, and the project of a lit workflow (`lit/2`). `layout/2` places the boxes as the
  design does, on a map 660 pixels high, and draws the lines as one path per tone.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Spend.Page, as: SpendPage
  alias MishkaAutomation.Spend.Words
  alias MishkaAutomationWeb.Control.{Box, Helpers, Machines}
  alias MishkaAutomationWeb.{Design, Routes}
  alias MishkaAutomationWeb.Overview.Parts, as: OverviewParts
  alias MishkaCmsCore.Localized

  @height 660
  @rows 21
  @providers 3
  @xs [{0, 13.4}, {18.8, 21.2}, {45.6, 15.8}, {67, 14.6}, {86.6, 13.4}]
  @triggers [:schedule, :event, :webhook, :chat, :signal, :manual]
  @tones ~w(dim idle warn wait fail run)a

  @doc "The height of the map, in pixels."
  @spec height() :: pos_integer()
  def height, do: @height

  @doc "The tones of the lines, drawn in this order (the moving ones last, on top)."
  @spec tones() :: [atom()]
  def tones, do: @tones

  @doc """
  The map's boxes and lines for `data` (`Control.Page.read/2`): `%{nodes:, links:, cols:}`. A box
  (`MishkaAutomationWeb.Control.Box`) holds the `rows` of its card, the page it
  opens (`href`), the log filter of its events (`ev`, nil when the log holds none of its) and
  `later`, true for a part that is not built yet.
  """
  @spec graph(map(), boolean(), %{optional(String.t()) => String.t()}) ::
          %{nodes: [Box.t()], links: [map()], cols: [map()]}
  def graph(data, all_sites? \\ false, site_names \\ %{}) do
    shown = shown_workflows(data.work)

    nodes =
      triggers(data.work) ++
        work(data.work, shown, all_sites?, site_names) ++
        done_by(data) ++ uses(data) ++ guards(data)

    by_id = Map.new(nodes, &{&1.id, &1})

    links =
      shown
      |> Enum.flat_map(&workflow_links/1)
      |> Kernel.++(fixed_links(data))
      |> Enum.filter(&(Map.has_key?(by_id, &1.a) and Map.has_key?(by_id, &1.b)))

    %{nodes: nodes, links: links, cols: cols()}
  end

  defp cols do
    [
      %{name: gettext("Starts from"), sub: gettext("triggers and channels"), line: "#17161a"},
      %{name: gettext("The work"), sub: gettext("projects and their workflows"), line: "#5b57d6"},
      %{
        name: gettext("Done by"),
        sub: gettext("the engine, teams, coding agents"),
        line: "#1f9d6b"
      },
      %{name: gettext("Uses"), sub: gettext("models, the hub, the library"), line: "#3d55b8"},
      %{name: gettext("Guarded by"), sub: gettext("people, levels, budgets"), line: "#e0a23a"}
    ]
  end

  ## 1. Starts from

  # TODO: the design's chat channels join the triggers once Automation has channels
  defp triggers(work) do
    for kind <- @triggers do
      counts = Map.fetch!(work.triggers, kind)

      %Box{
        id: "trig:#{kind}",
        col: 0,
        grp: gettext("Triggers"),
        kind: gettext("Trigger"),
        name: trigger_name(kind),
        n: OverviewParts.number(counts.total),
        state: if(counts.running > 0, do: :run, else: :ok),
        live: counts.running > 0,
        note: gettext("Workflows that start this way."),
        rows: [
          {gettext("Workflows"), OverviewParts.number(counts.total)},
          {gettext("Running now"), OverviewParts.number(counts.running)},
          {gettext("Failing"), OverviewParts.number(counts.failing)},
          {gettext("Waiting for a person"), OverviewParts.number(counts.waiting)}
        ],
        href: Routes.workflows_path(trigger: kind),
        opens: gettext("its workflows"),
        ev: {:started_by, started_by(kind)}
      }
    end
  end

  defp trigger_name(:schedule), do: gettext("Schedule")
  defp trigger_name(:event), do: gettext("CMS event")
  defp trigger_name(:webhook), do: gettext("Webhook")
  defp trigger_name(:chat), do: gettext("Chat")
  defp trigger_name(:signal), do: gettext("Signal")
  defp trigger_name(:manual), do: gettext("By hand")

  defp started_by(:manual), do: "person"
  defp started_by(kind), do: to_string(kind)

  ## 2. The work

  @doc """
  The workflows the map draws of `work` (`Control.Page.work/1`): of each project it read, in
  turn, its next most urgent workflow, until the column holds 21 boxes with a row kept for each
  project's "more" box and one for the projects it leaves out.
  """
  @spec shown_workflows(map()) :: [map()]
  def shown_workflows(work) do
    projects = work.shown
    more_projects = if work.projects > length(projects), do: 1, else: 0
    budget = max(@rows - 2 * length(projects) - more_projects, 0)

    projects
    |> Enum.map(& &1.workflows)
    |> take_turns(budget, [])
  end

  defp take_turns(_lists, 0, taken), do: taken

  defp take_turns(lists, budget, taken) do
    case Enum.reject(lists, &(&1 == [])) do
      [] ->
        taken

      lists ->
        {heads, rests} = lists |> Enum.map(fn [head | rest] -> {head, rest} end) |> Enum.unzip()
        picked = Enum.take(heads, budget)
        take_turns(rests, budget - length(picked), taken ++ picked)
    end
  end

  defp work(work, shown, all_sites?, site_names) do
    shown_ids = MapSet.new(shown, & &1.id)

    projects =
      Enum.flat_map(work.shown, fn project ->
        mine = Enum.filter(project.workflows, &MapSet.member?(shown_ids, &1.id))

        [project_node(project, all_sites?)] ++
          Enum.map(mine, &workflow_node(&1, site_names)) ++ more_node(project, length(mine))
      end)

    projects ++ more_projects_node(work)
  end

  defp project_node(project, all_sites?) do
    count = &Map.get(project.states, &1, 0)

    %Box{
      id: "prj:#{project.id}",
      col: 1,
      head: true,
      kind: gettext("Project"),
      name: project.name,
      n: OverviewParts.number(project.total),
      state: :ok,
      note:
        if(all_sites?,
          do: gettext("Counted over every site."),
          else: gettext("Every workflow of this project.")
        ),
      rows: [
        {gettext("Workflows"), OverviewParts.number(project.total)},
        {gettext("Healthy"), OverviewParts.number(count.(:healthy))},
        {gettext("Running now"), OverviewParts.number(count.(:running))},
        {gettext("Waiting for a person"), OverviewParts.number(count.(:waiting))},
        {gettext("Failing"), OverviewParts.number(count.(:failing))},
        {gettext("Paused and drafts"), OverviewParts.number(count.(:paused) + count.(:draft))}
      ],
      href: project_href(project.id),
      opens: gettext("its workflows"),
      ev: if(project.id, do: {:project_id, project.id}),
      project: project.id
    }
  end

  # The workflows of a project the map leaves out, as one box that opens them in the list.
  defp more_node(project, drawn) when project.total > drawn do
    more = project.total - drawn

    [
      %Box{
        id: "more:#{project.id}",
        col: 1,
        more: true,
        kind: gettext("More workflows"),
        name: gettext("+{$count} more", count: OverviewParts.number(more)),
        n: "",
        state: :idle,
        note: project.name,
        rows: [{gettext("Not drawn here"), OverviewParts.number(more)}],
        href: project_href(project.id),
        opens: gettext("its workflows"),
        project: project.id
      }
    ]
  end

  defp more_node(_project, _drawn), do: []

  defp more_projects_node(%{projects: count, shown: shown}) when count > length(shown) do
    more = count - length(shown)

    [
      %Box{
        id: "more:projects",
        col: 1,
        head: true,
        more: true,
        kind: gettext("More projects"),
        name:
          gettext(
            ".input {$count :number}\n.match $count\none {{+1 more project}}\n* {{+{$count} more projects}}",
            count: OverviewParts.number(more),
            count: more
          ),
        n: "",
        state: :idle,
        note: gettext("Projects with fewer urgent workflows."),
        rows: [{gettext("Not drawn here"), OverviewParts.number(more)}],
        href: Routes.projects_path(),
        opens: gettext("the projects")
      }
    ]
  end

  defp more_projects_node(_work), do: []

  defp project_href(nil), do: Routes.workflows_path()
  defp project_href(id), do: Routes.workflows_path(project: id)

  defp workflow_node(workflow, site_names) do
    state = workflow_state(workflow.state)
    level = Design.level(workflow.level)

    %Box{
      id: "wf:#{workflow.id}",
      col: 1,
      kind: gettext("Workflow"),
      name: workflow.name,
      n: "L#{workflow.level}",
      state: state,
      live: state in [:run, :wait],
      note: workflow.project,
      rows:
        site_row(site_names[Map.get(workflow, :site_id)]) ++
          [
            {gettext("State"), Design.workflow_state(workflow.state).label},
            {gettext("Level"), "#{workflow.level} · #{String.downcase(level.rule, :default)}"},
            {gettext("Starts from"), trigger_name(workflow.trigger)},
            {gettext("Runs today"), OverviewParts.number(Map.get(workflow, :runs_today) || 0)},
            {gettext("Finished well"), OverviewParts.share(Map.get(workflow, :well_share))}
          ],
      href: Routes.workflow_path(workflow.id),
      opens: gettext("the workflow"),
      ev: {:workflow_id, workflow.id},
      project: workflow.project_id,
      trigger: workflow.trigger
    }
  end

  defp site_row(nil), do: []
  defp site_row(name), do: [{gettext("Site"), name}]

  defp workflow_state(:failing), do: :fail
  defp workflow_state(:waiting), do: :wait
  defp workflow_state(:running), do: :run
  defp workflow_state(:paused), do: :pause
  defp workflow_state(:draft), do: :draft
  defp workflow_state(_healthy), do: :ok

  ## 3. Done by

  defp done_by(data) do
    %{runs: runs, pulse: pulse} = data

    engine =
      %Box{
        id: "engine",
        col: 2,
        grp: gettext("The engine"),
        kind: gettext("Engine"),
        name: gettext("The engine"),
        n: OverviewParts.number(runs.running),
        sub: gettext("runs every step"),
        state: if(runs.running > 0, do: :run, else: :ok),
        live: runs.running > 0,
        note: gettext("Every step of every run runs here."),
        rows: [
          {gettext("Running now"), OverviewParts.number(runs.running)},
          {gettext("Held for a place"), OverviewParts.number(pulse.held)},
          {gettext("Wait: something is off"), OverviewParts.number(pulse.needing)},
          {gettext("Runs today"), OverviewParts.number(runs.total)},
          {gettext("Failed today"), OverviewParts.number(runs.failed)},
          {gettext("Step types"), to_string(data.step_types)}
        ],
        href: Routes.runs_path(state: "running"),
        opens: gettext("the runs"),
        ev: {:by, "engine"}
      }

    [engine, teams() | Machines.boxes(data[:machines])]
  end

  # TODO: one box for each team, with its bots as `minis`, once teams are real (#58)
  defp teams do
    %Box{
      id: "teams",
      col: 2,
      grp: gettext("Teams"),
      kind: gettext("Team"),
      name: gettext("Teams"),
      n: "",
      later: true,
      sub: gettext("not built yet"),
      state: :idle,
      note: gettext("Bots that work together under one lead. They come with the bots' part."),
      href: Routes.bots_path(),
      opens: gettext("the bots")
    }
  end

  ## 4. Uses

  defp uses(data) do
    providers = models(data.models)
    skills = OverviewParts.number(data.skills)
    servers = Enum.map(data.hub_servers, &server_box/1)

    library = [
      %Box{
        id: "skills",
        col: 3,
        grp: gettext("Library"),
        kind: gettext("Skills"),
        name: gettext("Skills"),
        n: skills,
        slim: true,
        state: :ok,
        note: gettext("Instructions that go with every call of the steps that name them."),
        rows: [{gettext("Skills"), skills}],
        href: Routes.library_path(),
        opens: gettext("the library")
      },
      %Box{
        id: "knowledge",
        col: 3,
        grp: gettext("Library"),
        kind: gettext("Knowledge"),
        name: gettext("Knowledge"),
        n: data[:knowledge] && Localized.number(data.knowledge),
        slim: true,
        state: :ok,
        note: gettext("What the site's runs read."),
        rows: knowledge_rows(data[:knowledge]),
        href: Routes.knowledge_path(),
        opens: gettext("Knowledge")
      }
    ]

    providers ++ servers ++ library ++ connections(data.connections)
  end

  defp models([]),
    do: [no_provider(gettext("No model provider is connected yet, so no AI step can run."))]

  defp models(providers) do
    {shown, left} = Enum.split(providers, @providers)
    Enum.map(shown, &provider_box/1) ++ more_providers(length(left))
  end

  # On All sites one box a kind of provider, with how many sites have it.
  defp provider_box(%{sites: sites} = kind) do
    calls = kind.calls && OverviewParts.number(kind.calls)

    on_sites =
      gettext(
        ".input {$count :number}\n.match $count\none {{on 1 site}}\n* {{on {$count} sites}}",
        count: sites
      )

    %Box{
      id: "prov:" <> kind.id,
      col: 3,
      grp: gettext("Models"),
      kind: gettext("Model provider"),
      name: kind.name,
      n: calls,
      sub: on_sites,
      state: :ok,
      note: gettext("Answers the AI steps. Counted over every site."),
      rows:
        [{gettext("Sites"), Localized.number(sites)}] ++
          if(calls, do: [{gettext("Calls today"), calls}], else: []),
      href: Routes.settings_path("models"),
      opens: gettext("the models")
    }
  end

  defp provider_box(provider) do
    calls = provider.calls && OverviewParts.number(provider.calls)

    %Box{
      id: "prov:" <> provider.id,
      col: 3,
      grp: gettext("Models"),
      kind: gettext("Model provider"),
      name: provider.name,
      n: calls,
      sub: provider.sub,
      state: :ok,
      note: gettext("Answers the AI steps."),
      rows: if(calls, do: [{gettext("Calls today"), calls}], else: []),
      href: Routes.provider_path(provider.id),
      opens: gettext("its page")
    }
  end

  defp no_provider(note) do
    %Box{
      id: "prov",
      col: 3,
      grp: gettext("Models"),
      kind: gettext("Model provider"),
      name: gettext("Models"),
      n: "—",
      sub: gettext("no provider yet"),
      state: :idle,
      note: note,
      href: Routes.settings_path("models"),
      opens: gettext("the models")
    }
  end

  defp more_providers(0), do: []

  defp more_providers(left) do
    [
      %Box{
        id: "more:providers",
        col: 3,
        grp: gettext("Models"),
        kind: gettext("Model provider"),
        name: gettext("+{$count} more", count: left),
        n: "",
        more: true,
        slim: true,
        state: :ok,
        note: gettext("The other model providers."),
        href: Routes.settings_path("models"),
        opens: gettext("the models")
      }
    ]
  end

  defp knowledge_rows(nil), do: []
  defp knowledge_rows(read), do: [{gettext("Read by runs today"), Localized.number(read)}]

  defp server_box(%{id: nil} = server) do
    %Box{
      id: server_id(server),
      col: 3,
      grp: gettext("MCP hub"),
      kind: gettext("Tools in the CMS"),
      name: server.name,
      n: Localized.number(server.tools),
      slim: true,
      state: server_state(server.health),
      note: gettext("Tools agents and workflow steps call through the hub."),
      rows: [{gettext("Tools"), Localized.number(server.tools)}],
      href: Routes.hub_path(),
      opens: gettext("the MCP hub")
    }
  end

  defp server_box(server) do
    %Box{
      id: server_id(server),
      col: 3,
      grp: gettext("MCP hub"),
      kind: gettext("Outside server"),
      name: server.name,
      n: Localized.number(server.tools),
      slim: true,
      state: server_state(server.health),
      note: gettext("An outside server whose tools the hub hands on."),
      rows:
        site_row(server[:site]) ++
          [
            {gettext("Tools"), Localized.number(server.tools)},
            {gettext("Health"), health_text(server.health)}
          ],
      href: Routes.hub_server_path(server.id),
      opens: gettext("its page")
    }
  end

  defp server_id(%{id: nil, key: key}), do: "srv:cms:#{key}"
  defp server_id(%{key: key}), do: "srv:out:#{key}"

  defp server_state(health) when health in [:healthy, :some_off], do: :ok
  defp server_state(:slow), do: :warn
  defp server_state(:unreachable), do: :fail
  defp server_state(_off_or_unknown), do: :idle

  defp health_text(:healthy), do: gettext("Answers")
  defp health_text(:slow), do: gettext("Answers slowly")
  defp health_text(:unreachable), do: gettext("Does not answer")
  defp health_text(_unknown), do: gettext("Not checked yet")

  defp connections(nil), do: []

  defp connections(counts) do
    [
      %Box{
        id: "conns",
        col: 3,
        grp: gettext("Library"),
        kind: gettext("Connections"),
        name: gettext("Connections"),
        n: Localized.number(counts.total),
        slim: true,
        state: if(counts.look > 0, do: :warn, else: :ok),
        note: gettext("Keys and sign-ins to outside services, sealed."),
        rows: [
          {gettext("Connections"), Localized.number(counts.total)},
          {gettext("Healthy"), Localized.number(counts.ok)},
          {gettext("Not tested yet"), Localized.number(counts.untested)},
          {gettext("Needs a look"), Localized.number(counts.look)},
          {gettext("Paused"), Localized.number(counts.paused)}
        ],
        href: Routes.settings_path("connections"),
        opens: gettext("the connections")
      }
    ]
  end

  ## 5. Guarded by

  defp guards(data) do
    %{cards: cards} = data
    levels = data.work.levels
    owners = data.work.owners

    [
      %Box{
        id: "decisions",
        col: 4,
        kind: gettext("Decisions"),
        name: gettext("Decisions"),
        n: OverviewParts.number(cards.waiting),
        sub:
          if(cards.waiting > 0,
            do: gettext("wait for a person"),
            else: gettext("all answered")
          ),
        state: if(cards.waiting > 0, do: :wait, else: :ok),
        live: cards.waiting > 0,
        note: gettext("Cards a step sent to a person."),
        rows: [
          {gettext("Waiting now"), OverviewParts.number(cards.waiting)},
          {gettext("Asked today"), OverviewParts.number(cards.asked)},
          {gettext("Answered today"), OverviewParts.number(cards.answered)},
          {gettext("Expired today"), OverviewParts.number(cards.expired)}
        ],
        href: Routes.decisions_path(),
        opens: gettext("the decisions"),
        ev: {:source, :decision}
      },
      %Box{
        id: "trust",
        col: 4,
        kind: gettext("Trust"),
        name: gettext("Trust levels"),
        n: OverviewParts.number(data.asks),
        sub: gettext("ask to move up"),
        state: :ok,
        note: gettext("How much a workflow may do alone."),
        rows:
          for(
            level <- Design.levels(),
            do:
              {Design.level(level).label <>
                 " · " <>
                 String.downcase(Design.level(level).rule, :default),
               OverviewParts.number(Map.get(levels, level, 0))}
          ) ++ [{gettext("Ask to move up"), OverviewParts.number(data.asks)}],
        href: Routes.trust_path(),
        opens: gettext("trust and budgets")
      },
      budget_box(data[:spend])
    ] ++
      checks_box(data[:findings]) ++
      evals_box(data[:evals]) ++
      [
        %Box{
          id: "people",
          col: 4,
          kind: gettext("People"),
          name: gettext("People"),
          n: OverviewParts.number(data.people),
          sub: gettext("{$count} own workflows", count: OverviewParts.number(owners)),
          state: :ok,
          note: gettext("Who made what and who answers."),
          rows: [
            {gettext("People in the projects"), OverviewParts.number(data.people)},
            {gettext("Own a workflow"), OverviewParts.number(owners)}
          ],
          href: Routes.people_path(),
          opens: gettext("the people")
        }
      ]
  end

  # The Checks box: what the checks found on runs and still stands, red while a new one keeps a run
  # from going on.
  defp checks_box(:off), do: []

  defp checks_box(counts) do
    numbers = checks_numbers(counts)

    [
      %Box{
        id: "checks",
        col: 4,
        kind: gettext("Checks"),
        name: gettext("Checks"),
        n: numbers.n,
        sub: numbers.sub,
        state: numbers.state,
        note: gettext("What the rules, verifiers and judges of the steps found."),
        rows: numbers.rows,
        href: Routes.checks_path(),
        opens: gettext("Checks and learning")
      }
    ]
  end

  defp checks_numbers(nil),
    do: %{n: "—", sub: gettext("Not shown for your role"), state: :idle, rows: []}

  defp checks_numbers(%{new: new, known: known, keep: keep, runs: runs}) do
    %{
      n: OverviewParts.number(new),
      sub:
        gettext(
          ".input {$count :number}\n.match $count\none {{1 new finding}}\n* {{{$count} new findings}}",
          count: new
        ),
      state: if(keep > 0, do: :fail, else: :ok),
      rows: [
        {gettext("New"), OverviewParts.number(new)},
        {gettext("Known"), OverviewParts.number(known)},
        {gettext("Runs they keep"), OverviewParts.number(runs)}
      ]
    }
  end

  # The Evals box: the share of the cases that pass over the newest run of each suite. A share is
  # rounded down, and amber says that something got worse or a suite is under its bar.
  defp evals_box(:off), do: []

  defp evals_box(sums) do
    numbers = evals_numbers(sums)

    [
      %Box{
        id: "evals",
        col: 4,
        kind: gettext("Evals"),
        name: gettext("Evals"),
        n: numbers.n,
        sub: numbers.sub,
        state: numbers.state,
        note: gettext("Proof that every AI part still works."),
        rows: numbers.rows,
        href: Routes.evals_path(),
        opens: gettext("Evals")
      }
    ]
  end

  defp evals_numbers(nil),
    do: %{n: "—", sub: gettext("Not shown for your role"), state: :idle, rows: []}

  defp evals_numbers(%{counted: 0}),
    do: %{n: "—", sub: gettext("not run yet"), state: :idle, rows: []}

  defp evals_numbers(sums) do
    good = sums.suites - sums.under

    %{
      n: "#{div(sums.passing * 100, sums.counted)}%",
      sub: gettext("{$good} of {$count} suites", good: good, count: sums.suites),
      state: if(sums.under + sums.worse > 0, do: :warn, else: :ok),
      rows: [
        {gettext("Suites checked"), OverviewParts.number(sums.suites)},
        {gettext("Cases checked"), OverviewParts.number(sums.counted)},
        {gettext("Passing"), OverviewParts.number(sums.passing)},
        {gettext("Got worse"), OverviewParts.number(sums.worse)}
      ]
    }
  end

  # The Budgets box: the month's spend against the site's month budget
  # (`MishkaAutomation.Spend.Page.month/3`), or a dash for a reader who may not read usage.
  defp budget_box(month) do
    numbers = budget_numbers(month)

    %Box{
      id: "budget",
      col: 4,
      kind: gettext("Budgets"),
      name: gettext("Budgets"),
      n: numbers.n,
      sub: numbers.sub,
      state: numbers.state,
      note: gettext("Calls stop at the limit."),
      rows: numbers.rows,
      bar: numbers[:bar],
      href: Routes.trust_path(),
      opens: gettext("trust and budgets")
    }
  end

  defp budget_numbers(%{cap: %Decimal{} = cap} = month) do
    pct = round(month.pct)
    over? = pct > 90

    %{
      n: "#{pct}%",
      sub: Words.of(month.spent, month.unpriced_calls, SpendPage.money(cap, 0)),
      state: if(over?, do: :warn, else: :ok),
      rows: [
        {gettext("Spent this month"), Words.cost(month.spent, month.unpriced_calls)},
        {gettext("Limit"), SpendPage.money(cap, 0)}
      ],
      bar: {pct, if(over?, do: :wait, else: :run)}
    }
  end

  defp budget_numbers(%{cap: nil} = month) do
    %{
      n: Words.dollars(month.spent, month.unpriced_calls),
      sub: gettext("no limit set"),
      state: :ok,
      rows: [
        {gettext("Spent this month"), Words.cost(month.spent, month.unpriced_calls)},
        {gettext("Limit"), gettext("none")}
      ]
    }
  end

  defp budget_numbers(nil),
    do: %{n: "—", sub: gettext("Not shown for your role"), state: :ok, rows: []}

  ## The lines

  defp workflow_links(workflow) do
    id = "wf:#{workflow.id}"
    state = workflow_state(workflow.state)
    tone = tone(state)

    [
      link("trig:#{workflow.trigger}", id, if(state == :run, do: :run, else: :idle)),
      link(id, "engine", tone)
    ] ++ if(state == :wait, do: [link(id, "decisions", :wait)], else: [])
  end

  defp tone(:run), do: :run
  defp tone(:fail), do: :fail
  defp tone(:wait), do: :wait
  defp tone(_quiet), do: :idle

  defp fixed_links(data) do
    conns = if data.connections && data.connections.look > 0, do: :warn, else: :idle
    servers = Enum.map(data.hub_servers, &{server_id(&1), &1.health})

    providers = provider_ids(data.models)

    provider_links =
      Enum.flat_map(providers, &[link("engine", &1, :idle), link(&1, "budget", :idle)])

    server_links =
      Enum.flat_map(servers, fn {id, health} ->
        [link("engine", id, server_tone(health)), link(id, "trust", :idle)]
      end)

    [
      link("engine", "conns", conns),
      link("skills", "evals", :idle),
      link("knowledge", "evals", :idle),
      link("conns", "trust", :idle)
    ] ++ provider_links ++ server_links ++ Machines.links(data[:machines])
  end

  defp provider_ids([_ | _] = providers),
    do: providers |> Enum.take(@providers) |> Enum.map(&("prov:" <> &1.id))

  defp provider_ids(_none), do: ["prov"]

  defp server_tone(:slow), do: :warn
  defp server_tone(:unreachable), do: :fail
  defp server_tone(_answers), do: :idle

  defp link(a, b, tone), do: %{a: a, b: b, tone: tone}

  ## The focus

  @doc """
  The seeds of a focus in `graph`: `{:state, state}` the workflows in that state (and, for
  `:wait`, the held teams), `{:node, id}` that box (and, for a project, its workflows), nil none.
  """
  @spec seeds(map(), term()) :: [String.t()] | nil
  def seeds(_graph, nil), do: nil

  def seeds(graph, {:state, state}) do
    for node <- graph.nodes,
        node.state == state,
        (node.col == 1 and not node.head) or (state == :wait and node.col == 2),
        do: node.id
  end

  def seeds(graph, {:node, "prj:" <> _rest = id}) do
    project = Enum.find(graph.nodes, &(&1.id == id))
    project_id = project && project.project

    [
      id
      | for(
          node <- graph.nodes,
          node.col == 1,
          not node.head,
          node.project == project_id,
          do: node.id
        )
    ]
  end

  def seeds(_graph, {:node, id}), do: [id]

  @doc """
  The boxes `seeds` light in `graph`: the seeds, every box down the lines from them and every box
  up the lines to them, and the project of every lit workflow. nil lights every box.
  """
  @spec lit(map(), [String.t()] | nil) :: MapSet.t() | nil
  def lit(_graph, nil), do: nil

  def lit(graph, seeds) do
    forward = Enum.group_by(graph.links, & &1.a, & &1.b)
    backward = Enum.group_by(graph.links, & &1.b, & &1.a)
    start = MapSet.new(seeds)

    on =
      start
      |> walk(MapSet.to_list(start), forward)
      |> walk(MapSet.to_list(start), backward)

    projects =
      for node <- graph.nodes,
          node.col == 1,
          not node.head,
          MapSet.member?(on, node.id),
          do: "prj:#{node.project}"

    MapSet.union(on, MapSet.new(projects))
  end

  defp walk(on, [], _edges), do: on

  defp walk(on, [id | queue], edges) do
    next = edges |> Map.get(id, []) |> Enum.reject(&MapSet.member?(on, &1))
    walk(Enum.into(next, on), queue ++ next, edges)
  end

  ## The layout

  @doc """
  The boxes of `graph` placed as the design places them, lit by `lit` (nil lights all): each box
  with `x`, `w` (percent of the width), `y` and `box` (pixels), `lit?`, and its look; the group
  captions (`caps`); the lines as one path for each tone (`paths`, a dim one for lines outside a
  focus); and the grid of the column heads.
  """
  @spec layout(map(), MapSet.t() | nil) :: map()
  def layout(graph, lit) do
    {placed, caps} =
      graph.nodes
      |> Enum.group_by(& &1.col)
      |> Enum.reduce({%{}, []}, fn {col, nodes}, {placed, caps} ->
        {col_placed, col_caps} = place_column(col, nodes)
        {Map.merge(placed, col_placed), caps ++ col_caps}
      end)

    nodes =
      for node <- graph.nodes do
        place = Map.fetch!(placed, node.id)
        Map.merge(node, Map.put(place, :lit?, lit == nil or MapSet.member?(lit, node.id)))
      end

    %{
      nodes: nodes,
      caps: caps,
      paths: paths(graph.links, placed, lit),
      grid: grid(),
      height: @height
    }
  end

  defp place_column(col, nodes) do
    {x, w} = Enum.at(@xs, col)
    groups = nodes |> Enum.map(& &1.grp) |> Enum.reject(&is_nil/1) |> Enum.dedup() |> length()
    total = Enum.reduce(nodes, groups * 17, &(height_of(&1) + &2))

    gap =
      case length(nodes) do
        1 -> 0
        count -> min(44, (@height - total) / (count - 1))
      end

    {placed, caps, _y, _grp} =
      Enum.reduce(nodes, {%{}, [], 0, nil}, fn node, {placed, caps, y, grp} ->
        {caps, y} =
          case node.grp do
            nil ->
              {caps, y}

            ^grp ->
              {caps, y}

            new ->
              {caps ++ [%{x: x, y: y, text: new}], y + 17}
          end

        place = %{x: x, w: w, y: y, h: height_of(node), box: box_of(node)}
        {Map.put(placed, node.id, place), caps, y + height_of(node) + gap, node.grp || grp}
      end)

    {placed, caps}
  end

  defp height_of(%{col: 0}), do: 38
  defp height_of(%{col: 1, head: true}), do: 30
  defp height_of(%{col: 1}), do: 28
  defp height_of(%{col: 2, minis: minis}) when is_list(minis), do: 60
  defp height_of(%{col: 2, id: "engine"}), do: 44
  defp height_of(%{col: 2}), do: 40
  defp height_of(%{col: 3, slim: true}), do: 32
  defp height_of(%{col: 3}), do: 44
  defp height_of(_guard), do: 78

  defp box_of(%{minis: minis}) when is_list(minis), do: 40
  defp box_of(node), do: height_of(node)

  defp paths(links, placed, lit) do
    links
    |> Enum.group_by(&path_tone(&1, lit), &curve(&1, placed))
    |> then(fn by_tone ->
      Map.new(@tones, &{&1, by_tone |> Map.get(&1, []) |> Enum.join(" ")})
    end)
  end

  defp path_tone(%{a: a, b: b, tone: tone}, lit) do
    case lit == nil or (MapSet.member?(lit, a) and MapSet.member?(lit, b)) do
      true -> tone
      false -> :dim
    end
  end

  defp curve(%{a: a, b: b}, placed) do
    from = Map.fetch!(placed, a)
    to = Map.fetch!(placed, b)
    x1 = (from.x + from.w) * 10
    y1 = from.y + from.box / 2
    x2 = to.x * 10
    y2 = to.y + to.box / 2
    dx = (x2 - x1) * 0.5

    "M#{Helpers.one_decimal(x1)} #{Helpers.one_decimal(y1)}C#{Helpers.one_decimal(x1 + dx)} #{Helpers.one_decimal(y1)} #{Helpers.one_decimal(x2 - dx)} #{Helpers.one_decimal(y2)} #{Helpers.one_decimal(x2)} #{Helpers.one_decimal(y2)}"
  end

  @doc "Where the column `index` (0 to 4) stands on the map: `{left, width}` in percent."
  @spec column(non_neg_integer()) :: {float(), float()}
  def column(index), do: Enum.at(@xs, index)

  defp grid do
    @xs
    |> Enum.with_index()
    |> Enum.map_join(" ", fn
      {{_x, w}, 0} ->
        "#{w}%"

      {{x, w}, index} ->
        {px, pw} = Enum.at(@xs, index - 1)
        "#{Helpers.one_decimal(x - px - pw)}% #{w}%"
    end)
  end

  @doc """
  The log filter of the events of the box `id` names, as `MishkaAutomation.Run.Log.filter/2`
  takes it, worked out from the id alone so an address can carry it: a workflow's lines, a
  project's, the runs a trigger starts, the engine's or the decision cards'. `%{}` for a box whose
  events the log does not hold, or an id that is not one.
  """
  @spec events(String.t() | nil) :: map()
  def events("wf:" <> id), do: uuid(:workflow_id, id)
  def events("prj:" <> id), do: uuid(:project_id, id)

  def events("trig:" <> kind) do
    case Enum.find(@triggers, &(to_string(&1) == kind)) do
      nil -> %{}
      kind -> %{started_by: started_by(kind)}
    end
  end

  def events("engine"), do: %{by: "engine"}
  def events("decisions"), do: %{source: "decision"}
  def events(_id), do: %{}

  defp uuid(key, id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> %{key => id}
      :error -> %{}
    end
  end
end
