# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ControlPageTest do
  @moduledoc """
  The Control room: each vital sign, box and line is the read its page uses; a site admin, a
  master in one site and a master on All sites each read their own; one site never sees another's
  lines or runs; a run's lines slide into the log live; an empty site reads zeros and says no line
  matches; a run with a retry, a wait and held time is drawn as its trace; and the page's read
  costs the same queries whatever the number of workflows.
  """
  # serve_localhost!/1 marks the CMS installed for the whole node; the engine's processes share
  # the sandbox.
  use MishkaAutomation.ConnCase, async: false

  import ExUnit.CaptureLog
  import MishkaAutomation.Test.Spend
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Engine.Lane
  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Run.List, as: RunList
  alias MishkaAutomation.Run.Log
  alias MishkaAutomation.RunEvent
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Control.Map, as: ControlMap
  alias MishkaAutomationWeb.Control.{Page, Parts, Trace}
  alias MishkaAutomationWeb.Live.Admin.Dashboard.Control.Index
  alias MishkaCmsCore.Localized

  @path "/admin/dashboard/automation/control"

  setup :serve_localhost!
  setup :automation_site

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    MishkaAutomation.Test.Work.reset()
  end

  defp draft(name, steps) do
    %{
      "meta" => %{"name" => name},
      "triggers" => [%{"type" => "manual"}],
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" =>
        steps
        |> Enum.chunk_every(2, 1, :discard)
        |> Enum.map(fn [from, to] -> %{"from" => from["id"], "to" => to["id"]} end)
    }
  end

  defp work(id, tries \\ 1),
    do: %{
      "id" => id,
      "type" => "test.work",
      "name" => "Work " <> id,
      "retry" => %{"max_attempts" => tries, "backoff_seconds" => 1}
    }

  defp ask(id),
    do: %{
      "id" => id,
      "type" => "approval",
      "name" => "Approve the post",
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

  defp workflow!(ctx, name, steps \\ nil) do
    %{project_id: ctx.project.id, draft: draft(name, steps || [work("a")])}
    |> published_workflow!(opts(ctx))
  end

  defp ran!(ctx, workflow, input \\ %{}) do
    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx))
    drain()
    run
  end

  defp open(user, path \\ @path) do
    {:ok, view, _html} = live(log_in(build_conn_for_host(), user), path)
    render_async(view)
    view
  end

  defp text(view, selector) do
    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> unmarked()
    |> String.trim()
  end

  defp value(view, key), do: text(view, "[data-testid=control-vital-#{key}] [data-role=value]")

  defp all(view, selector, attribute) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.attribute(attribute) |> List.first() |> words_of()))
  end

  defp words_of(nil), do: nil
  defp words_of(text), do: unmarked(text)

  defp lines(view), do: all(view, "[data-testid=control-line]", "data-seq")

  defp events(ctx) do
    RunEvent
    |> Ash.Query.sort(seq: :desc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  describe "each part is its source's read" do
    setup ctx do
      quiet = workflow!(ctx, "Weekly digest")
      failing = workflow!(ctx, "Restock shelves")
      ran!(ctx, quiet)
      ran!(ctx, failing, %{"fail_steps" => ["a"]})
      %{quiet: quiet, failing: failing}
    end

    @tag :capture_log
    test "the vital signs are the Runs page's tiles and the reader's deck", ctx do
      read = Page.read(ctx.admin)

      assert read.runs == RunList.run_counts(ctx.admin, "today")
      assert read.cards.deck == RunList.cards(ctx.admin, :deck_waiting)
      assert read.runs.total == 2
      assert read.runs.failed == 1
      assert Enum.sum(read.pulse.started) == 2
      assert read.pulse.at_once == MishkaAutomation.Settings.Defaults.at_once(ctx.site.id)

      view = open(ctx.admin)
      assert unmarked(value(view, "today")) == "2"
      assert value(view, "running") == to_string(read.runs.running)
      assert unmarked(value(view, "waiting")) == "0"
      assert has_element?(view, "[data-testid=control-vital-running]", words("Running now"))

      assert text(view, "[data-testid=control-vital-running] [data-role=note]") =~
               ~r/^#{read.runs.running} runs?, #{read.pulse.busy} of #{read.pulse.at_once} places in use$/
    end

    test "the model calls say how many are out of the site's limit, and how long the next one waits",
         ctx do
      note = fn ->
        text(open(ctx.admin), "[data-testid=control-vital-models] [data-role=note]")
      end

      assert unmarked(note.()) =~ "0 of 20 out now, 0 tokens"

      run = start_run!(%{workflow_id: ctx.quiet.id, input: %{}}, opts(ctx))

      for {step_id, lane} <- [{"ask", :call}, {"note", :work}] do
        MishkaAutomation.StepRun
        |> Ash.Changeset.for_create(
          :record,
          %{
            run_id: run.id,
            step_id: step_id,
            type: "ai.agent",
            key: "#{run.id}:#{step_id}:1",
            execution_id: "#{run.id}:#{step_id}:1:1",
            lane: lane
          },
          tenant: ctx.site.id,
          context: %{private: %{ash_oban?: true}}
        )
        |> Ash.create!()
      end

      assert %{out: 1, limit: 20, behind: 0} = Page.read(ctx.admin).calls_out

      %{"primary_key" => %{"id" => run.id}}
      |> MishkaAutomation.Engine.Workers.Advance.new(queue: Lane.calls())
      |> Ecto.Changeset.change(
        state: "available",
        scheduled_at: DateTime.add(DateTime.utc_now(), -90)
      )
      |> MishkaAutomation.Repo.insert!()

      assert %{behind: behind} = Page.read(ctx.admin).calls_out
      assert behind >= 90_000
      assert unmarked(note.()) =~ ~r/^1 of 20 out now, the next in line waits 1m 3\ds$/
    end

    test "a box of the map writes a thousand and more with its separator", ctx do
      read = Page.read(ctx.admin)
      looked = %{total: 1229, ok: 1229, untested: 0, look: 0, paused: 0}
      servers = [%{id: nil, key: "cms", name: "CMS", tools: 1117, health: :healthy}]

      boxes =
        Map.new(
          ControlMap.graph(%{read | knowledge: 2554, connections: looked, hub_servers: servers}).nodes,
          &{&1.id, &1}
        )

      assert %{n: "2,554", rows: [{_read, "2,554"}]} = boxes["knowledge"]
      assert %{n: "1,229", rows: [{_all, "1,229"}, {_healthy, "1,229"} | _]} = boxes["conns"]
      assert %{n: "1,117", rows: [{_tools, "1,117"}]} = boxes["srv:cms:cms"]
    end

    test "Models are the site's providers with their calls today, and Skills the Library's",
         ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      nodes = fn read -> Map.new(ControlMap.graph(read).nodes, &{&1.id, &1}) end

      none = nodes.(Page.read(ctx.admin))
      assert %{state: :idle, n: "—"} = none["prov"]
      assert %{state: :ok} = none["skills"]
      skills = MishkaAutomation.Skills.library(ctx.site.id).all
      assert none["skills"].n == to_string(skills)

      view = open(ctx.admin)
      %{provider: provider} = AI.provider!(AI.stand_in!(), opts)

      MishkaAutomation.create_skill!(
        %{
          title: "House style",
          category: :writing,
          files: [
            %{
              path: "SKILL.md",
              text: "---\nname: house-style\ndescription: When we write.\n---\nBe plain."
            }
          ]
        },
        opts
      )

      for _ <- 1..3,
          do: usage!(ctx.site, provider: provider.kind, model: "stand-in-small", kind: :model)

      usage!(ctx.site, provider: "another", model: "other", kind: :model)
      usage!(create_site!(), provider: provider.kind, model: "stand-in-small", kind: :model)

      box = "prov:" <> provider.slug
      read = Page.read(ctx.admin)
      boxes = nodes.(read)
      assert %{n: "3", name: name} = boxes[box]
      assert name == provider.name
      refute boxes["prov"]
      assert boxes["skills"].n == to_string(skills + 1)

      links = ControlMap.graph(read).links
      assert Enum.any?(links, &(&1.a == "engine" and &1.b == box))
      assert Enum.any?(links, &(&1.a == box and &1.b == "budget"))

      settled(view)
      assert view |> render() |> unmarked() =~ provider.name, "a provider made elsewhere is drawn"

      reader =
        create_user_with_permissions!(["admin:dashboard:automation:project"],
          site_id: ctx.site.id
        )

      assert %{n: nil, rows: []} = nodes.(Page.read(reader))[box], "no numbers without usage"

      every = Page.read(create_admin("models-map@example.com"))
      assert [%{id: kind, sites: 1}] = every.models
      assert kind == to_string(provider.kind)
      assert %{n: n} = nodes.(every)["prov:" <> kind]

      assert n != "—",
             "on All sites a provider is drawn by its kind, with the calls of every site"
    end

    test "two providers of one kind keep their own calls, and the fourth waits behind a box",
         ctx do
      opts = [actor: ctx.admin, tenant: ctx.site.id, fallback: false]

      made =
        for index <- 1..5 do
          model = "model-#{index}"
          made = AI.provider!(AI.stand_in!(), [models: [model]] ++ opts)

          for _ <- 1..index//1,
              do: usage!(ctx.site, provider: made.provider.kind, model: model, kind: :model)

          made.provider
        end

      {models, asked} = queries(fn -> Page.models(ctx.admin) end)
      assert Enum.map(models, & &1.calls) == [5, 4, 3, 2, 1]
      assert Enum.map(models, & &1.id) == made |> Enum.reverse() |> Enum.map(& &1.slug)
      assert [_first, _second, _third] = asked

      nodes = ControlMap.graph(Page.read(ctx.admin)).nodes
      assert Enum.count(nodes, &String.starts_with?(&1.id, "prov:")) == 3
      assert %{name: more} = Enum.find(nodes, &(&1.id == "more:providers"))
      assert unmarked(more) == "+2 more"

      master = create_admin("more-models@example.com")
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      every = open(create_admin("every-site@example.com"))
      assert has_element?(every, "h1", "The whole install, live")

      for user <- [ctx.admin, master] do
        view = open(user)
        assert has_element?(view, "h1", "This site, live")

        assert has_element?(
                 view,
                 ~s([data-testid=control-node][data-id="more:providers"]),
                 words("+2 more")
               )
      end
    end

    test "the tool calls a minute and the hub's servers are the call log's and the site's",
         ctx do
      other = create_site!()
      now = DateTime.utc_now()

      call =
        &Ash.Seed.seed!(
          MishkaAutomation.HubCall,
          Map.merge(
            %{
              group: "dev",
              tool: "workflows.read",
              outcome: :ok,
              inserted_at: DateTime.add(now, -5, :second)
            },
            &1
          )
        )

      call.(%{site_id: ctx.site.id})
      call.(%{site_id: ctx.site.id, outcome: :failed})
      call.(%{site_id: ctx.site.id, run_id: Ash.UUID.generate()})
      call.(%{site_id: ctx.site.id, run_id: Ash.UUID.generate(), tool_step: true})
      call.(%{site_id: ctx.site.id, inserted_at: DateTime.add(now, -10, :minute)})
      call.(%{site_id: other.id})

      down =
        Ash.Seed.seed!(MishkaAutomation.HubServer, %{
          site_id: ctx.site.id,
          name: "Tracker",
          url: "https://tracker.example.com/mcp",
          auth: "oauth",
          prefix: "tracker",
          health: :unreachable,
          tools: [%{"name" => "list"}, %{"name" => "close"}]
        })

      read = Page.read(ctx.admin)
      assert %{count: 3, bad: 1} = read.tool_calls
      assert Enum.sum(read.tool_calls.spans) == 3
      assert [%{id: id, tools: 2, health: :unreachable} | _cms] = read.hub_servers
      assert id == down.id

      nodes = Map.new(ControlMap.graph(read).nodes, &{&1.id, &1})
      assert %{state: :fail, n: "2"} = nodes["srv:out:" <> down.id]
      refute Enum.any?(Map.keys(nodes), &(&1 in ["srv:github", "srv:shop"]))

      view = open(ctx.admin)
      assert value(view, "tools") == "3"

      assert text(view, "[data-testid=control-vital-tools] [data-role=note]") =~
               "1 refused or failed"

      master = create_user_with_permissions!(["admin:dashboard:*"])
      every = Page.read(%{master | site_id: nil})
      assert every.tool_calls.count == 4
      assert [%{id: id, site: site_name} | cms] = every.hub_servers
      assert {id, site_name} == {down.id, ctx.site.name}
      assert Enum.all?(cms, &is_nil(&1.id))
    end

    @tag :capture_log
    test "the map's workflows and their states are the Workflows list's", ctx do
      read = Page.read(ctx.admin)
      graph = ControlMap.graph(read)

      states =
        for node <- graph.nodes,
            node.col == 1,
            not node.head,
            into: %{},
            do: {node.name, node.state}

      assert states == %{"Weekly digest" => :ok, "Restock shelves" => :fail}

      view = open(ctx.admin)
      ids = all(view, "[data-testid=control-node]", "data-id")
      assert "wf:#{ctx.failing.id}" in ids
      assert "prj:#{ctx.project.id}" in ids

      assert has_element?(
               view,
               ~s([data-testid=control-node][data-id="wf:#{ctx.failing.id}"][data-state=fail])
             )

      assert has_element?(view, "[data-testid=control-focus-fail] [data-role=count]", "1")
      assert has_element?(view, ~s([data-testid=control-focus-fail][title="1 workflow failing"]))

      assert has_element?(
               view,
               ~s([data-testid=control-focus-run][aria-label="0 workflows running"])
             )
    end

    @tag :capture_log
    test "the log's rows are the site's lines, newest first, and its counts their counts", ctx do
      every = events(ctx)
      view = open(ctx.admin, @path <> "?level=debug")

      assert lines(view) == Enum.map(every, &to_string(&1.seq))

      counts = Page.log_counts(ctx.admin, %{since: DateTime.add(DateTime.utc_now(), -3600)})
      assert counts.total == length(every)
      assert counts.levels.error == Enum.count(every, &(Log.level_of(&1.kind) == :error))
      assert counts.sources.run == Enum.count(every, &(Log.source_of(&1.kind) == :run))

      assert text(view, "[data-testid=control-source-run] [data-role=count]") ==
               to_string(counts.sources.run)

      assert unmarked(text(view, "[data-testid=control-head-sub]")) =~
               "boxes on the map, #{counts.total} events in the last 60 minutes."
    end

    @tag :capture_log
    test "a level, a source, a word and a box keep only their lines, in the address", ctx do
      view = open(ctx.admin)

      view |> element("[data-testid=control-levels-error]") |> render_click()
      assert_patch(view, @path <> "?level=error")
      render_async(view)
      assert Enum.uniq(all(view, "[data-testid=control-line]", "data-level")) == ["error"]

      view |> element("[data-testid=control-source-run]") |> render_click()
      assert_patch(view, @path <> "?level=error&source=run")
      render_async(view)
      assert ["run_failed"] = Enum.map(lines(view), &kind_of(ctx, &1))

      view = open(ctx.admin, @path <> "?level=debug&box=wf:#{ctx.quiet.id}")
      assert has_element?(view, "[data-testid=control-events-chip]", "Weekly digest")
      workflows = view |> lines() |> Enum.map(&workflow_of(ctx, &1)) |> Enum.uniq()
      assert workflows == [ctx.quiet.id]

      run = hd(events(ctx)).run_id
      view = open(ctx.admin, @path <> "?level=debug&q=" <> Log.trace_id(run))
      assert view |> lines() |> Enum.map(&run_of(ctx, &1)) |> Enum.uniq() == [run]
    end
  end

  defp line(ctx, seq) do
    Enum.find(events(ctx), &(to_string(&1.seq) == seq))
  end

  defp kind_of(ctx, seq), do: line(ctx, seq).kind
  defp run_of(ctx, seq), do: line(ctx, seq).run_id

  defp workflow_of(ctx, seq) do
    run_id = run_of(ctx, seq)
    run = Ash.get!(MishkaAutomation.Run, run_id, tenant: ctx.site.id, authorize?: false)
    run.workflow_id
  end

  describe "whose lines" do
    setup ctx do
      other = create_site!(name: "elsewhere")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      other_ctx = %{site: other, admin: other_admin}
      other_project = create_project!(%{name: "Shop"}, actor: other_admin, tenant: other.id)

      theirs =
        %{project_id: other_project.id, draft: draft("Theirs", [work("a")])}
        |> published_workflow!(actor: other_admin, tenant: other.id)

      their_run = ran!(other_ctx, theirs)
      ran!(ctx, workflow!(ctx, "Ours"))

      %{other: other, other_admin: other_admin, their_run: their_run}
    end

    test "a site admin reads only their site's map, lines and runs", ctx do
      view = open(ctx.admin, @path <> "?level=debug")

      refute render(view) =~ "Theirs"
      assert value(view, "today") == "1"

      ours = events(ctx) |> Enum.map(&to_string(&1.seq)) |> MapSet.new()
      assert view |> lines() |> MapSet.new() |> MapSet.subset?(ours)
      refute has_element?(view, "[data-testid=control-event-site]")
      refute has_element?(view, "[data-testid=control-pick-site]")
      assert has_element?(view, "[data-testid=control-pick-team] select[disabled]", "Any team")

      {lines, _more?, _keyset} = Page.log(ctx.admin, %{level: "debug"})
      assert Enum.all?(lines, &(&1.site_id == ctx.site.id))

      assert {:error, :not_found} = Page.trace(ctx.admin, ctx.their_run.id)
      view = open(ctx.admin, @path <> "?trace=#{ctx.their_run.id}")
      refute has_element?(view, "[data-testid=control-trace]")
      assert has_element?(view, "[data-testid=control-trace-gone]", "This run is not here")
      assert has_element?(view, "[data-testid=control-trace-gone]", "or it was a try")

      view |> element("[data-testid=control-trace-gone-close]") |> render_click()
      assert_patch(view, @path)
      refute has_element?(view, "[data-testid=control-trace-gone]")
    end

    test "the map of every site asks as many queries with five sites as with two", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      connect = fn site, admin -> AI.provider!(AI.stand_in!(), actor: admin, tenant: site.id) end
      admin_of = &create_user_with_permissions!(["*"], site_id: &1.id)
      connect.(ctx.site, ctx.admin)
      connect.(ctx.other, admin_of.(ctx.other))
      read = fn -> {Page.models(master), Page.hub_servers(master), Page.pulse(master).at_once} end

      {{[%{sites: 2}], _servers, two_places}, two} = queries(read)

      for _n <- 1..3 do
        site = create_site!()
        connect.(site, admin_of.(site))
      end

      {{[%{sites: 5}], _servers, places}, five} = queries(read)
      assert length(five) == length(two)
      assert places > two_places, "the places are those of every site"
    end

    test "a master reads every site on All sites, and one once it is picked", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])

      view = open(master, @path <> "?level=debug")
      assert unmarked(value(view, "today")) == "2"
      assert unmarked(render(view)) =~ "Theirs"
      assert has_element?(view, "[data-testid=control-event-site]")
      assert has_element?(view, "[data-testid=control-pick-site]")

      assert MapSet.new(sites_of(ctx, lines(view))) == MapSet.new([ctx.site.id, ctx.other.id])

      {:ok, %{name: site_name}} = MishkaCmsCore.Runtime.States.SiteState.get(ctx.site.id)

      tips =
        all(view, "[data-testid=control-node][data-id^='wf:'] [data-testid=control-tip]", "class")

      assert tips != []
      assert render(view) =~ ~r/>Site<\/span>\s*<span[^>]*>\s*#{Regex.escape(site_name)}/

      chips = all(view, "[data-testid=control-line-site]", "title")
      assert "Site: #{site_name}" in chips

      # A row's press closes every other row's details before it opens its own.
      [press | _rows] = all(view, "[data-testid=control-line] button.mk-row", "phx-click")
      assert unmarked(press) =~ "[data-testid=control-line-more]:not("
      assert unmarked(press) =~ ~s("hide")

      view = open(master, @path <> "?level=debug&site=#{ctx.other.id}")
      assert ctx |> sites_of(lines(view)) |> Enum.uniq() == [ctx.other.id]

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)

      view = open(master, @path <> "?level=debug")
      assert unmarked(value(view, "today")) == "1"
      refute unmarked(render(view)) =~ "Theirs"
      refute has_element?(view, "[data-testid=control-event-site]")
      refute has_element?(view, "[data-testid=control-line-site]")
      assert view |> lines() |> MapSet.new() == events(ctx) |> MapSet.new(&to_string(&1.seq))
    end
  end

  defp sites_of(ctx, seqs) do
    sites =
      for site <- [ctx.site, ctx.other],
          line <- Ash.read!(RunEvent, tenant: site.id, authorize?: false),
          into: %{},
          do: {to_string(line.seq), site.id}

    Enum.map(seqs, &Map.fetch!(sites, &1))
  end

  @tag :capture_log
  test "the log says its times in the site's time zone, and names it once", ctx do
    site_zone!(ctx, "Asia/Kolkata")

    ran!(ctx, workflow!(ctx, "Restock shelves"))
    line = hd(events(ctx))
    local = Trace.clock(line.at, "Asia/Kolkata")
    refute local == Calendar.strftime(line.at, "%H:%M:%S")

    view = open(ctx.admin, @path <> "?level=debug")

    assert has_element?(
             view,
             ~s([data-testid=control-line][data-seq="#{line.seq}"]),
             words(local)
           )

    assert attribute_words(view, "[data-testid=control-log-zone]", "title") == [
             "Times in #{SiteClock.zone_name("Asia/Kolkata")}"
           ]
  end

  test "a run's lines slide into the log live, and its counts follow", ctx do
    workflow = workflow!(ctx, "Restock shelves")
    view = open(ctx.admin, @path <> "?level=debug")
    assert lines(view) == []

    ref = watch_telemetry([Index.log_event(), Index.read_event()])
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()

    assert_receive {[:mishka_cms, :automation_control, :log], ^ref, %{lines: added},
                    %{newer: true}}
                   when added > 0

    assert_receive {[:mishka_cms, :automation_control, :read], ^ref, _measurements, _meta}

    shown = lines(view)
    assert shown != []
    assert Enum.all?(shown, &(run_of(ctx, &1) == run.id))
    assert shown == Enum.sort_by(shown, &String.to_integer/1, :desc)
    assert value(view, "today") == "1"
    refute has_element?(view, "[data-testid=control-bars-quiet]")
  end

  test "an empty site reads zeros, an empty map column, quiet bars and no line", ctx do
    view = open(ctx.admin)

    assert value(view, "running") == "0"
    assert value(view, "today") == "0"
    assert value(view, "waiting") == "0"
    assert lines(view) == []
    assert has_element?(view, "[data-testid=control-log-empty-title]", "Nothing happened yet")
    refute has_element?(view, "[data-testid=control-log-clear]")
    assert has_element?(view, "[data-testid=control-bars-quiet]", "Nothing happened")

    refute Enum.any?(
             all(view, "[data-testid=control-node]", "data-id"),
             &String.starts_with?(&1, "wf:")
           )

    assert has_element?(view, "[data-testid=control-focus-all] [data-role=count]")
  end

  test "quiet bars say nothing happened, or with a filter on that nothing passes it", ctx do
    ran!(ctx, workflow!(ctx, "Restock shelves"))

    view = open(ctx.admin)
    refute has_element?(view, "[data-testid=control-bars-quiet]")

    view = open(ctx.admin, @path <> "?q=no-such-words")
    assert has_element?(view, "[data-testid=control-bars-quiet]", "passes these filters")
    refute has_element?(view, "[data-testid=control-bars-quiet]", "Nothing happened")

    view = open(ctx.admin, @path <> "?level=error")
    assert has_element?(view, "[data-testid=control-bars-quiet]", "passes these filters")

    view = open(ctx.admin, @path <> "?source=check")
    assert has_element?(view, "[data-testid=control-bars-quiet]", "passes these filters")
  end

  describe "a run as a trace" do
    @tag :capture_log
    test "shows its held time, its steps, each try, the pause before the retry and the card",
         ctx do
      workflow = workflow!(ctx, "Publish a post", [work("a", 2), ask("ask")])
      run = ran!(ctx, workflow, %{"fail_once" => ["a"]})

      [retry] =
        MishkaAutomation.Wait
        |> Ash.Query.filter(run_id == ^run.id and purpose == :retry)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      retry
      |> Ash.Changeset.for_update(:expire, %{},
        tenant: ctx.site.id,
        context: %{private: %{ash_oban?: true}},
        authorize?: false
      )
      |> Ash.update!()

      drain()

      first =
        MishkaAutomation.StepRun
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.Query.sort(inserted_at: :asc)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)
        |> hd()

      Ash.Seed.update!(run, %{inserted_at: DateTime.add(first.inserted_at, -5, :second)})

      assert {:ok, read} = Page.trace(ctx.admin, run.id)
      trace = Trace.build(read)

      assert trace.id == Log.trace_id(run.id)
      assert trace.state == :wait

      kinds = Enum.map(trace.rows, &{&1.kind, &1.state, &1.child?})
      assert {:held, :held, false} = hd(kinds)
      assert unmarked(hd(trace.rows).note) =~ "waited 5"
      assert Enum.count(trace.rows, &(&1.kind == :try)) == 2
      assert Enum.any?(trace.rows, &(&1.kind == :try and &1.state == :fail))
      assert Enum.any?(trace.rows, &(&1.kind == :try and &1.state == :done))

      assert Enum.any?(
               trace.rows,
               &(&1.kind == :timer and unmarked(&1.name) =~ "pause before the next try")
             )

      assert Enum.any?(trace.rows, &(&1.kind == :human and &1.state == :wait))

      assert Enum.any?(trace.rows, &(&1.kind != :try and unmarked(&1.note) =~ "2 tries"))

      assert Enum.all?(trace.rows, &(&1.left >= 0 and &1.left + &1.width <= 100.01))

      view = open(ctx.admin, @path <> "?trace=#{run.id}")
      assert has_element?(view, "[data-testid=control-trace-title]", words("Publish a post"))
      assert has_element?(view, "[data-testid=control-trace-state][data-state=wait]")
      assert length(all(view, "[data-testid=control-span]", "data-kind")) == length(trace.rows)

      assert has_element?(view, "[data-testid=control-line-trace][phx-value-open]")
      render_click(view, "trace", %{"run" => run.id, "open" => "true"})
      assert has_element?(view, "[data-testid=control-trace-title]", words("Publish a post"))

      view |> element("[data-testid=control-trace-only]") |> render_click()
      assert_patch(view, @path <> "?only=1&trace=#{run.id}")
      render_async(view)
      assert view |> lines() |> Enum.map(&run_of(ctx, &1)) |> Enum.uniq() == [run.id]

      assert unmarked(view |> element("[data-testid=control-trace-only]") |> render()) =~
               "!bg-[#f2f1fc]"
    end
  end

  @tag :capture_log
  test "a step that waits for its time draws its bar from its start to the run's now", ctx do
    delay = %{
      "id" => "later",
      "type" => "delay",
      "name" => "Wait",
      "settings" => %{"seconds" => 60}
    }

    run = ran!(ctx, workflow!(ctx, "Check later", [work("a"), delay]))
    now = DateTime.utc_now()
    Ash.Seed.update!(run, %{inserted_at: DateTime.add(now, -10, :second)})

    for step <- step_runs(run, tenant: ctx.site.id, authorize?: false) do
      at = DateTime.add(now, if(step.step_id == "a", do: -9, else: -8), :second)
      done = step.finished_at && DateTime.add(at, 1, :second)
      Ash.Seed.update!(step, %{inserted_at: at, finished_at: done})
    end

    assert {:ok, read} = Page.trace(ctx.admin, run.id)
    built = Trace.build(read)

    waiting = Enum.find(built.rows, &(&1.name == "2. Wait"))
    assert waiting.state == :wait
    assert_in_delta waiting.left + waiting.width, 100.0, 0.1

    work = Enum.find(built.rows, &(&1.name == "1. Work a"))
    assert work.left <= waiting.left
  end

  @tag :capture_log
  test "a trace's chips are the design's: a running run against its usual time, its own spend",
       ctx do
    workflow = workflow!(ctx, "Weekly digest")
    ran!(ctx, workflow)
    running = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))

    usage!(ctx.site, run_id: running.id, tokens_in: 1_200, tokens_out: 440, cost: "0.0123")
    usage!(ctx.site, run_id: Ecto.UUID.generate(), tokens_in: 9_000, cost: "1")

    assert {:ok, read} = Page.trace(ctx.admin, running.id)
    built = Trace.build(read)
    stats = Map.new(built.stats, &{&1.key, &1.value})

    assert Enum.map(built.stats, & &1.key) ==
             ~w(Started Took Steps Calls Tokens Cost Project Level)

    assert stats["Took"] =~ "of about"
    assert stats["Project"] == ctx.project.name
    assert stats["Tokens"] == "1,640"
    assert stats["Cost"] == "$0.0123"

    unpriced = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    usage!(ctx.site, run_id: unpriced.id, provider: "nobody", model: "unknown")
    assert {:ok, read} = Page.trace(ctx.admin, unpriced.id)
    assert %{value: "no price"} = Enum.find(Trace.build(read).stats, &(&1.key == "Cost"))
  end

  test "a filter no line passes says so and offers to clear the filters", ctx do
    ran!(ctx, workflow!(ctx, "Weekly digest"))
    view = open(ctx.admin, @path <> "?q=nothing-has-this-word")

    assert lines(view) == []
    assert has_element?(view, "[data-testid=control-log-empty-title]", "No event matches")
    assert has_element?(view, "[data-testid=control-log-clear]")

    long = String.duplicate("unbroken", 15)
    view = open(ctx.admin, @path <> "?q=" <> long)
    assert text(view, "[data-testid=control-log-empty-text]") =~ long

    assert view |> element("[data-testid=control-log-empty-text]") |> render() =~
             "[overflow-wrap:anywhere]"
  end

  test "a filter over a window with no event says no event matches, and no count says 0 of 0",
       ctx do
    view = open(ctx.admin, @path <> "?q=nothing-has-this-word")

    assert has_element?(view, "[data-testid=control-log-empty-title]", "No event matches")
    assert has_element?(view, "[data-testid=control-log-clear]")
    refute has_element?(view, "[data-testid=control-log-count]")

    quiet = open(ctx.admin)
    assert has_element?(quiet, "[data-testid=control-log-empty-title]", "Nothing happened yet")
    refute has_element?(quiet, "[data-testid=control-log-clear]")
  end

  test "a box of the map opens its sheet on a touch screen, which focuses on it and shuts", ctx do
    workflow = workflow!(ctx, "Weekly digest")
    view = open(ctx.admin)

    box =
      "[data-testid=control-node][data-id='wf:#{workflow.id}'] [data-testid=control-node-sheet]"

    view |> element(box) |> render_click()
    assert has_element?(view, "[data-testid=control-box-sheet][data-id='wf:#{workflow.id}']")

    view |> element("[data-testid=control-sheet-focus]") |> render_click()
    refute has_element?(view, "[data-testid=control-box-sheet]")

    chip = "[data-testid=control-phone-focus] [aria-pressed=true]"
    assert text(view, chip) =~ "Weekly digest"
    assert has_element?(view, "[data-testid=control-phone-clear-focus]", "Clear the focus")

    view |> element("[data-testid=control-phone-clear-focus]") |> render_click()
    refute has_element?(view, "[data-testid=control-phone-clear-focus]")
    refute text(view, chip) =~ "Weekly digest"

    view |> element(box) |> render_click()
    view |> element("[data-testid=control-box-sheet] button[aria-label=Close]") |> render_click()
    refute has_element?(view, "[data-testid=control-box-sheet]")
  end

  describe "The map below 1420px" do
    test "keeps its desktop shape in a box that pans and zooms, with no stage list", ctx do
      workflow!(ctx, "Weekly digest")
      view = open(ctx.admin)

      assert has_element?(view, "#control-map-view[phx-hook=PanZoom][data-zoom-event=map_zoom]")
      assert has_element?(view, "#control-map-view[data-zoom-width='#{Parts.map_width()}']")
      assert has_element?(view, "[data-testid=control-map]:not(.max-\\[1420px\\]\\:hidden)")
      assert has_element?(view, "[data-testid=control-map-view] [data-testid=control-canvas]")
      refute has_element?(view, "[data-testid=control-stages]")

      assert zoom(view) == {"fit", "Fit"}
      assert has_element?(view, "#control-map-view[data-zoom-fit=true]")
      assert text(view, "[data-testid=control-map-zoom-hint]") == "Pinch or press + to zoom in"
      assert has_element?(view, "[data-testid=control-map-zoom-out][disabled]")
      assert has_element?(view, "[data-testid=control-map-zoom-fit][disabled]")
      assert drawing_zoom(view) =~ "--pz-zoom: var(--pz-fit, 1)"
    end

    test "+ and - step the zoom from the fit the box measured, and Fit goes back", ctx do
      view = open(ctx.admin)
      render_hook(view, "map_zoom", %{"fit" => 0.344})

      press = fn to ->
        view |> element("[data-testid=control-map-zoom-#{to}]") |> render_click()
      end

      press.("in")
      assert zoom(view) == {"0.52", "52%"}
      assert has_element?(view, "#control-map-view[data-zoom-fit=false]")
      assert text(view, "[data-testid=control-map-zoom-hint]") == "Drag to move, pinch to zoom"
      assert drawing_zoom(view) =~ "--pz-zoom: 0.52"

      for _ <- 1..2, do: press.("in")
      assert zoom(view) == {"1.17", "117%"}

      press.("out")
      assert zoom(view) == {"0.78", "78%"}

      press.("fit")
      assert zoom(view) == {"fit", "34%"}

      press.("in")
      press.("out")
      assert zoom(view) == {"fit", "34%"}

      for _ <- 1..6, do: render_click(view, "map_zoom", %{"to" => "in"})
      assert zoom(view) == {"2.0", "200%"}
      assert has_element?(view, "[data-testid=control-map-zoom-in][disabled]")
    end

    test "a pinch keeps the zoom the fingers lifted at, no bigger than 200%, no smaller than the fit",
         ctx do
      view = open(ctx.admin)
      render_hook(view, "map_zoom", %{"fit" => 0.5})

      render_hook(view, "map_zoom", %{"zoom" => 1.137})
      assert zoom(view) == {"1.137", "114%"}

      render_hook(view, "map_zoom", %{"zoom" => 9})
      assert zoom(view) == {"2.0", "200%"}

      render_hook(view, "map_zoom", %{"zoom" => 0.4})
      assert zoom(view) == {"fit", "50%"}
    end

    test "a fit the hook sends out of range is kept between 5% and 100%", ctx do
      view = open(ctx.admin)

      render_hook(view, "map_zoom", %{"fit" => 7})
      render_click(view, "map_zoom", %{"to" => "in"})
      assert zoom(view) == {"1.5", "150%"}

      render_hook(view, "map_zoom", %{"fit" => "wide"})
      render_click(view, "map_zoom", %{"to" => "fit"})
      assert zoom(view) == {"fit", "Fit"}
    end
  end

  test "the page's styles open a box's sheet where there is no hover or the pointer is coarse" do
    html = Phoenix.LiveViewTest.render_component(&Parts.styles/1, %{nonce: nil, trace: nil})

    assert html =~ "@media (hover:none),(pointer:coarse){"
    assert html =~ ".cr-node .cr-sheet{display:block}"
  end

  defp zoom(view) do
    html = view |> element("[data-testid=control-map-zoom]") |> render()
    [data] = Regex.run(~r/data-zoom="([^"]+)"/, html, capture: :all_but_first)
    {data, text(view, "[data-testid=control-map-zoom-level]")}
  end

  defp drawing_zoom(view) do
    html = view |> element("[data-testid=control-map-drawing]") |> render()
    [style] = Regex.run(~r/style="([^"]+)"/, html, capture: :all_but_first)
    style
  end

  test "on a phone All runs, New alert and Export the log come first, over the vital signs",
       ctx do
    view = open(ctx.admin)
    html = view |> settled() |> render()

    assert has_element?(view, "[data-testid=control-phone-actions].max-\\[640px\\]\\:flex")

    for {testid, words} <- [
          {"control-phone-all-runs", "All runs"},
          {"control-phone-new-alert", "New alert"},
          {"control-phone-export", "Export the log"}
        ] do
      assert text(view, "[data-testid=control-phone-actions] [data-testid=#{testid}]") == words
    end

    [before_vitals, _after] = String.split(html, ~s(data-testid="control-vitals"), parts: 2)
    assert before_vitals =~ ~s(data-testid="control-phone-actions")

    view |> element("[data-testid=control-phone-new-alert]") |> render_click()
    assert has_element?(view, "#control-alert-form-1-form")
  end

  test "the thumb bar marks Overview, counts the waiting cards and its More opens the section's sheet",
       ctx do
    MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 3, :attention, ctx.site.id)

    on_exit(fn ->
      MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 0, :plain, ctx.site.id)
    end)

    view = open(ctx.admin)

    assert has_element?(view, ~s([data-testid=thumb-overview][aria-current=page]))
    refute has_element?(view, ~s([data-testid=thumb-workflows][aria-current=page]))
    assert text(view, "[data-testid=thumb-decisions-count]") == "3"
    assert [more] = all(view, "[data-testid=thumb-more]", "phx-click")
    assert more =~ "#admin-section-sheet"

    sheet = view |> element("#admin-section-sheet-portal") |> render()
    assert sheet =~ ~s(href="#{@path}")
  end

  test "the thumb bar counts no card for a person who reads only their own", ctx do
    MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 70, :attention, ctx.site.id)

    on_exit(fn ->
      MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 0, :plain, ctx.site.id)
    end)

    view =
      ["admin:dashboard:automation:workflow"]
      |> create_user_with_permissions!(site_id: ctx.site.id)
      |> open()

    assert has_element?(view, "[data-testid=thumb-decisions]")
    refute has_element?(view, "[data-testid=thumb-decisions-count]")
  end

  # Drawn where the core hands no `@sidebar_counts`, the bar reads the site's numbers itself.
  test "the thumb bar that is handed no counts asks who reads the number too", ctx do
    MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 70, :attention, ctx.site.id)

    on_exit(fn ->
      MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 0, :plain, ctx.site.id)
    end)

    draw = fn permission ->
      person = create_user_with_permissions!([permission], site_id: ctx.site.id)
      render_component(&MishkaAutomationWeb.ThumbBar.thumb_bar/1, user: person)
    end

    assert draw.("admin:dashboard:automation:*") =~ "thumb-decisions-count"

    narrow = draw.("admin:dashboard:automation:decision")
    assert narrow =~ "thumb-decisions"
    refute narrow =~ "thumb-decisions-count"
  end

  test "the thumb bar's Decisions count moves while the page is open", ctx do
    on_exit(fn ->
      MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 0, :plain, ctx.site.id)
    end)

    view = open(ctx.admin)
    refute has_element?(view, "[data-testid=thumb-decisions-count]")

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, MishkaCmsCore.Sidebar.Counts.topic())
    MishkaCmsCore.Sidebar.Counts.put("automation.decisions", 2, :attention, ctx.site.id)
    assert_receive {:sidebar_count, "automation.decisions", 2, :attention, _site_id}

    assert text(view, "[data-testid=thumb-decisions-count]") == "2"
  end

  test "the search keeps 120 characters, in the field and in the address", ctx do
    view = open(ctx.admin)
    assert has_element?(view, ~s([data-testid=control-search][maxlength="120"]))

    long = String.duplicate("a", 300)

    view
    |> element("[data-testid=control-filters]")
    |> render_change(%{"q" => long, "by" => "", "site" => ""})

    assert_patch(view, @path <> "?q=" <> String.duplicate("a", 120))
  end

  @tag :capture_log
  test "a sandbox run's trace carries the Sandbox pill, a real run's none", ctx do
    workflow = workflow!(ctx, "Weekly digest")
    sandbox = start_run!(%{workflow_id: workflow.id, sandbox: true}, opts(ctx))
    real = ran!(ctx, workflow)

    view = open(ctx.admin, @path <> "?trace=#{sandbox.id}")
    assert has_element?(view, "[data-testid=control-trace-sandbox]", "Sandbox")

    view = open(ctx.admin, @path <> "?trace=#{real.id}")
    assert has_element?(view, "[data-testid=control-trace]")
    refute has_element?(view, "[data-testid=control-trace-sandbox]")
  end

  @tag :capture_log
  test "Escape closes an open trace, as it closes a box's sheet", ctx do
    run = ran!(ctx, workflow!(ctx, "Weekly digest"))
    view = open(ctx.admin, @path <> "?trace=#{run.id}")
    assert has_element?(view, "[data-testid=control-trace]")

    view |> element("[data-testid=control-trace]") |> render_keydown(%{"key" => "Escape"})

    refute has_element?(view, "[data-testid=control-trace]")
  end

  describe "a site of a thousand workflows" do
    # Six workflows made through their actions, one of them failing, then a thousand more in
    # twelve projects written in one insert, as the design-scale seed writes them.
    setup ctx do
      failing = workflow!(ctx, "Restock shelves")
      ran!(ctx, failing, %{"fail_steps" => ["a"]})
      for name <- ["Two", "Three", "Four", "Five", "Six"], do: workflow!(ctx, name)
      # The hub keeps its rules in memory from their first read on, which is no query of the page.
      Kept.of(ctx.site.id)
      %{failing: failing}
    end

    defp thousand!(ctx) do
      projects =
        for index <- 1..12,
            do: create_project!(%{name: "Team #{index}"}, opts(ctx))

      now = DateTime.utc_now()

      rows =
        for index <- 1..1_000 do
          project = Enum.at(projects, rem(index, 12))

          %{
            id: Ecto.UUID.dump!(Ash.UUIDv7.generate()),
            site_id: Ecto.UUID.dump!(ctx.site.id),
            project_id: Ecto.UUID.dump!(project.id),
            owner_id: Ecto.UUID.dump!(ctx.admin.id),
            name: "Flow #{index}",
            state: Enum.at(["draft", "active", "paused"], rem(index, 3)),
            level: rem(index, 4) + 1,
            draft: %{
              "triggers" => [%{"type" => Enum.at(~w(schedule webhook event), rem(index, 3))}]
            },
            inserted_at: now,
            updated_at: now
          }
        end

      MishkaAutomation.Repo.insert_all("mishka_automation_workflows", rows)
    end

    @tag :capture_log
    test "the page's read costs the same queries as for six and counts every workflow", ctx do
      {six, few} = queries(fn -> Page.read(ctx.admin) end)
      assert six.work.total == 6

      thousand!(ctx)
      {read, many} = queries(fn -> Page.read(ctx.admin) end)

      assert length(few) == length(many)
      assert length(many) <= 27

      work = read.work
      assert work.total == 1_006
      assert work.projects == 13
      assert work.states.failing == 1
      assert work.states.draft == 333
      assert Enum.sum(Map.values(work.levels)) == 1_006
      assert Enum.sum_by(work.triggers, fn {_kind, counts} -> counts.total end) == 1_006
      assert work.owners == 1
    end

    @tag :capture_log
    test "the map draws a capped few boxes, and folds the rest into More boxes", ctx do
      thousand!(ctx)
      read = Page.read(ctx.admin)
      work = read.work

      loaded = Enum.flat_map(work.shown, & &1.workflows)
      assert length(work.shown) == Page.projects()
      assert length(loaded) <= Page.projects() * Page.per_project()
      assert Enum.all?(work.shown, &(length(&1.workflows) <= Page.per_project()))
      assert hd(work.shown).id == ctx.project.id
      assert hd(hd(work.shown).workflows).id == ctx.failing.id

      graph = ControlMap.graph(read)
      column = Enum.filter(graph.nodes, &(&1.col == 1))
      assert length(column) <= 21

      assert Enum.any?(
               column,
               &(&1.id == "more:projects" and unmarked(&1.name) == "+8 more projects")
             )

      assert Enum.count(column, &String.starts_with?(&1.id, "more:")) == 6

      view = open(ctx.admin)
      assert has_element?(view, "[data-testid=control-focus-fail] [data-role=count]", words("1"))
      assert unmarked(text(view, "[data-testid=control-head-sub]")) =~ "1,006 workflows"

      assert has_element?(
               view,
               ~s([data-testid=control-node][data-id="more:#{ctx.project.id}"])
             )
    end
  end

  test "the map follows a project renamed, a person added, a connection made and a step type off",
       ctx do
    workflow!(ctx, "Restock shelves")
    view = open(ctx.admin)
    ref = watch_telemetry([Index.read_event()])
    people = text(view, "[data-testid=control-node][data-id=people]")

    MishkaAutomation.update_project!(ctx.project, %{name: "Warehouse"}, opts(ctx))
    assert_receive {[:mishka_cms, :automation_control, :read], ^ref, _measures, _meta}
    assert render(view) =~ "Warehouse"

    member = create_user_with_permissions!([], site_id: ctx.site.id)

    ctx
    |> opts()
    |> Keyword.merge(project_id: ctx.project.id, user_id: member.id)
    |> MishkaAutomation.Dev.Generator.project_member()
    |> MishkaAutomation.Dev.Generator.generate()

    assert_receive {[:mishka_cms, :automation_control, :read], ^ref, _measures, _meta}
    refute text(view, "[data-testid=control-node][data-id=people]") == people

    ctx
    |> opts()
    |> MishkaAutomation.Dev.Generator.connection()
    |> MishkaAutomation.Dev.Generator.generate()

    assert_receive {[:mishka_cms, :automation_control, :read], ^ref, _measures, _meta}

    MishkaAutomation.turn_step_type_off!("test.work", "Not here", opts(ctx))
    assert_receive {[:mishka_cms, :automation_control, :read], ^ref, _measures, _meta}
  end

  test "a burst of changes reads the map at most once every refresh, the waiting ones with it",
       ctx do
    previous = Application.get_env(:mishka_automation, :control_refresh_every)
    Application.put_env(:mishka_automation, :control_refresh_every, 60_000)
    on_exit(fn -> Application.put_env(:mishka_automation, :control_refresh_every, previous) end)

    workflow = workflow!(ctx, "Restock shelves")
    view = open(ctx.admin)
    ref = watch_telemetry([Index.read_event()])

    for _run <- 1..3, do: start_run!(%{workflow_id: workflow.id}, opts(ctx))
    settled(view)

    assert value(view, "today") == "0"
    refute_received {[:mishka_cms, :automation_control, :read], ^ref, _measures, _meta}

    # its turn comes: the three runs are read at once
    send(view.pid, :read_top)
    assert_receive {[:mishka_cms, :automation_control, :read], ^ref, %{workflows: 1}, _meta}
    assert value(view, "today") == "3"
  end

  test "the log's levels and sources count nothing before the log is read", ctx do
    ran!(ctx, workflow!(ctx, "Restock shelves"))

    for user <- [ctx.admin, create_user_with_permissions!(["*"])] do
      {:ok, view, html} = live(log_in(build_conn_for_host(), user), @path)

      for part <- ~w(control-levels control-sources control-phone-log-head) do
        doc = html |> LazyHTML.from_document() |> LazyHTML.query("[data-testid=#{part}]")
        assert Enum.count(doc) == 1
        refute LazyHTML.text(doc) =~ ~r/\d/
      end

      render_async(view)
      assert has_element?(view, "[data-testid=control-levels-error]", "0")
    end
  end

  test "the Overview's Control room button opens the page", ctx do
    view = open(ctx.admin, "/admin/dashboard/automation")

    assert view |> element("[data-testid=home-control-room]") |> render() =~
             ~s(href="#{@path}")
  end

  describe "Export the log" do
    @describetag :capture_log

    setup ctx do
      quiet = workflow!(ctx, "Weekly digest")
      failing = workflow!(ctx, "Restock shelves")
      ran!(ctx, quiet)
      ran!(ctx, failing, %{"fail_steps" => ["a"]})
      :ok
    end

    defp csv(body), do: String.split(body, "\r\n", trim: true)

    defp download_src(view) do
      [src] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=control-log-download]")
        |> LazyHTML.attribute("src")

      src
    end

    defp notices(ctx) do
      MishkaCmsCore.Notify.Notification
      |> Ash.Query.filter(
        user_id == ^ctx.admin.id and type == "automation:control:log_export_ready"
      )
      |> Ash.read!(authorize?: false, tenant: ctx.site.id)
    end

    defp export_form(view) do
      view |> element("[data-testid=control-export]") |> render_click()
      [form] = all(view, "[id^=control-export-form-] form", "id")
      form
    end

    defp export!(view, values) do
      form = export_form(view)
      view |> form("#" <> form) |> render_submit(%{"form" => values})
      drain()
      view
    end

    defp downloaded(user, view) do
      build_conn_for_host()
      |> log_in(user)
      |> get(download_src(view))
      |> response(200)
      |> csv()
    end

    test "Make the file writes the lines the filters keep in the background, then downloads it",
         ctx do
      ref = watch_telemetry([[:mishka_cms, :automation_log_export, :made]])
      count = ctx |> events() |> Enum.count(&(Log.level_of(&1.kind) == :error))

      view = open(ctx.admin, @path <> "?level=error")
      form = export_form(view)

      assert unmarked(text(view, "label:has(input[value=filters])")) =~ "#{count} events now"
      assert unmarked(text(view, "[data-testid=control-export-note]")) =~ "Events of "

      view |> form("#" <> form) |> render_submit(%{"form" => %{"format" => "csv"}})

      assert has_element?(view, "[data-testid=control-export-make][disabled]")
      refute has_element?(view, "[data-testid=control-log-download]")

      drain()

      assert_received {[:mishka_cms, :automation_log_export, :made], ^ref, %{lines: ^count},
                       %{format: :csv}}

      assert unmarked(render(view)) =~
               "The file is ready: automation-events.csv with #{count} events."

      src = download_src(view)
      conn = build_conn_for_host() |> log_in(ctx.admin) |> get(src)
      [header | rows] = conn |> response(200) |> csv()

      assert unmarked(header) ==
               "when,level,source,kind,workflow,run,step,by,took,trace," <>
                 "model,tokens_in,tokens_out,cost,tool,server,connection,machine,agent"

      assert length(rows) == count
      assert Enum.all?(rows, &(unmarked(&1) =~ ",error,"))
      assert Enum.any?(rows, &(unmarked(&1) =~ "Restock shelves"))
      refute Enum.any?(rows, &(unmarked(&1) =~ "Weekly digest"))
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert unmarked(disposition) =~ "automation-events.csv"

      assert [%{link: ^src} = notice] = notices(ctx)
      assert unmarked(notice.icon) == "hero-arrow-down-tray"
      assert MishkaCmsCore.Notify.download?(notice)

      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

      assert_error_sent(404, fn -> build_conn_for_host() |> log_in(stranger) |> get(src) end)
    end

    test "the form refuses no level and a choice with no line, each with a plain sentence",
         ctx do
      view = open(ctx.admin)
      form = export_form(view)

      html = view |> form("#" <> form) |> render_submit(%{"form" => %{"levels" => [""]}})
      assert html =~ "Pick at least one level."

      view = open(ctx.admin, @path <> "?q=nothing-says-this")
      form = export_form(view)

      html = view |> form("#" <> form) |> render_submit(%{"form" => %{"format" => "csv"}})
      assert html =~ "There is nothing to export."

      drain()
      refute has_element?(view, "[data-testid=control-log-download]")
      assert [] = Ash.read!(MishkaAutomation.LogExport, opts(ctx))
      assert [] = notices(ctx)
    end

    test "a site admin exports only their site; a master on All sites every site, with its name",
         ctx do
      other = create_site!(name: "elsewhere")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      project = create_project!(%{name: "Shop"}, actor: other_admin, tenant: other.id)

      theirs =
        %{project_id: project.id, draft: draft("Theirs", [work("a")])}
        |> published_workflow!(actor: other_admin, tenant: other.id)

      ran!(%{site: other, admin: other_admin}, theirs)

      every = %{"format" => "csv", "levels" => ~w(debug info warn error)}

      view = export!(open(ctx.admin, @path <> "?level=debug"), every)
      [_header | rows] = downloaded(ctx.admin, view)
      assert length(rows) == length(events(ctx))
      refute Enum.any?(rows, &(&1 =~ "Theirs"))

      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master, @path <> "?level=debug")
      form = export_form(view)
      assert text(view, "[data-testid=control-export-note]") =~ "every site"
      view |> form("#" <> form) |> render_submit(%{"form" => every})
      drain()

      [header | rows] = downloaded(master, view)

      assert String.starts_with?(header, "site,when,")
      assert Enum.any?(rows, &String.starts_with?(&1, "elsewhere,"))
      assert Enum.any?(rows, &(&1 =~ "Theirs"))

      view = export!(open(master, @path <> "?level=debug&site=#{other.id}"), every)
      [_header | rows] = downloaded(master, view)
      assert Enum.all?(rows, &String.starts_with?(&1, "elsewhere,"))

      :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
      view = export!(open(master, @path <> "?level=debug"), every)
      [header | rows] = downloaded(master, view)

      refute header =~ "site"
      assert length(rows) == length(events(ctx))
      refute Enum.any?(rows, &(&1 =~ "Theirs"))
    end

    test "a file is swept after 7 days", ctx do
      kept = MishkaAutomation.make_log_export!(%{}, opts(ctx))
      old = MishkaAutomation.make_log_export!(%{}, opts(ctx))
      drain()
      Ash.Seed.update!(old, %{expires_at: DateTime.add(DateTime.utc_now(), -1, :minute)})

      AshOban.Test.schedule_and_run_triggers({MishkaAutomation.LogExport, :sweep},
        with_recursion: true
      )

      assert [%{id: id}] = Ash.read!(MishkaAutomation.LogExport, opts(ctx))
      assert id == kept.id
    end
  end

  test "the log search keeps what was typed, tags too, in the box, the address and the search",
       ctx do
    view = open(ctx.admin)
    render_async(view)
    typed = "<script>alert(1)</script>"

    view |> element("#control-log-filters form") |> render_change(%{"q" => typed})
    to = assert_patch(view)
    assert to |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query() |> Map.get("q") == typed

    html = render_async(view)
    assert all(view, "#control-log-filters input[name=q]", "value") == [typed]
    assert text(view, "[data-testid=control-log-empty]") =~ typed
    refute html =~ typed
  end

  describe "Alerts on the log" do
    setup ctx do
      run = ran!(ctx, workflow!(ctx, "Restock shelves"))
      %{run: run}
    end

    defp alert!(ctx, attrs \\ %{}) do
      %{name: "Step errors", source: "step", level: "error", more_than: 2, within: 5}
      |> Map.merge(%{people: [ctx.admin.id], quiet: false})
      |> Map.merge(attrs)
      |> MishkaAutomation.create_alert!(opts(ctx))
    end

    defp failed_lines!(ctx, count, message \\ "The shop answered 401") do
      for _line <- 1..count//1 do
        Ash.Seed.seed!(RunEvent, %{
          site_id: ctx.site.id,
          run_id: ctx.run.id,
          kind: "step_failed",
          message: message
        })
      end
    end

    # Waits for the page to show a read of `count` alerts. A change of the page's own is read twice
    # (the page reads it, and its broadcast reads it again in place of the first), so a test waits
    # for the read that shows it, not for the task render_async happened to see.
    defp await_alerts(ref, ctx, count) do
      site_id = ctx.site.id

      assert_receive {[:mishka_cms, :automation_control, :read], ^ref, %{alerts: ^count},
                      %{site_id: ^site_id}}
    end

    defp chip(_view, alert), do: "[data-testid=control-alert-chip][data-id='#{alert.id}']"

    defp alert_names(view), do: all(view, "[data-testid=control-alert-chip]", "data-id")

    @deliver "#control-alert-window [data-role=gervaz-multi-select][id$=_deliver]"
    @quiet_label "#control-alert-window [data-role=automation-toggle-label]"
    @quiet_note "#control-alert-window [data-role=gervaz-toggle-note]"

    defmodule SixChats do
      @moduledoc false
      use MishkaInstaller.Event.Hook, event: "automation:alert:deliver", initial: %{priority: 50}

      @impl true
      def call(%{alert: nil, targets: targets} = state) do
        chats = for n <- 1..6, do: %{key: "chat#{n}", label: "Chat #{n}"}
        {:reply, %{state | targets: targets ++ chats}}
      end

      def call(%{target: "chat" <> _n} = state), do: {:reply, %{state | delivered: true}}
      def call(state), do: {:reply, state}
    end

    defp alert_values(extra) do
      Map.merge(
        %{
          "name" => "Shop 401",
          "source" => "step",
          "level" => "error",
          "more_than" => "1",
          "within" => "10"
        },
        extra
      )
    end

    # The deliver choices the form shows now, `{value, hidden?}`; `:all` counts the hidden too.
    defp boxes(view, field, which \\ :shown) do
      doc = view |> render() |> LazyHTML.from_fragment()
      boxes = "#control-alert-window [data-role=gervaz-multi-select][id$=_#{field}]"
      shown = doc |> LazyHTML.query("#{boxes} > div:not([hidden]) input[type=checkbox]")
      all = doc |> LazyHTML.query("#{boxes} input[type=checkbox]")

      case which do
        :shown -> shown |> LazyHTML.attribute("value") |> Enum.map(&{&1, false})
        :all -> LazyHTML.attribute(all, "value")
      end
    end

    defp tell_options(view, text) do
      picker = "#control-alert-window [id^=multi-select-][id$=-people]"

      view
      |> element("#control-alert-form-1-form")
      |> render_change(%{"_search_people" => text, "_target" => ["_search_people"]})

      view
      |> settled()
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#{picker} [role=option]")
      |> Enum.map(&String.trim(LazyHTML.text(&1)))
    end

    test "New alert makes an alert of the site, shows its chip under the log, and Undo takes it away",
         ctx do
      view = open(ctx.admin)
      ref = watch_telemetry([Index.read_event()])

      assert unmarked(text(view, "[data-testid=control-alerts-text]")) ==
               "No alert watches this log"

      view |> element("[data-testid=control-alerts-new]") |> render_click()
      assert has_element?(view, "#control-alert-form-1-form")
      send(view.pid, {:form_cancelled, MishkaAutomation.Alert})
      render(view)
      refute has_element?(view, "#control-alert-form-1-form")

      view |> element("[data-testid=control-new-alert]") |> render_click()
      assert has_element?(view, "#control-alert-form-2-form")
      refute has_element?(view, "#control-alert-window [phx-value-filter=site_id]")

      view
      |> form("#control-alert-form-2-form")
      |> render_submit(%{
        "form" => %{
          "name" => "Shop 401",
          "source" => "step",
          "level" => "error",
          "contains" => "401",
          "more_than" => "1",
          "within" => "10"
        }
      })

      await_alerts(ref, ctx, 1)
      assert [alert] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      assert unmarked(alert.name) == "Shop 401"
      assert alert.site_id == ctx.site.id
      assert alert.people == [ctx.admin.id]
      assert unmarked(render(view)) =~ "watches the log now"

      assert unmarked(text(view, "[data-testid=control-alerts-text]")) ==
               "1 alert watches this log"

      assert unmarked(text(view, chip(view, alert) <> " [data-role=count]")) == "0 now"

      send(view.pid, {:toast_undo, {:alert_gone, alert.id}})
      await_alerts(ref, ctx, 0)
      assert Ash.read!(MishkaAutomation.Alert, opts(ctx)) == []
      assert alert_names(view) == []
    end

    test "New alert offers the bell, a card and what plugins add, five at most then +N more; a way no plugin delivers is refused in words",
         ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=control-new-alert]") |> render_click()
      assert boxes(view, "deliver") == [{"bell", false}, {"card", false}]
      refute unmarked(render(view)) =~ "Needs a plugin"

      html =
        view
        |> form("#control-alert-form-1-form")
        |> render_submit(%{"form" => alert_values(%{"deliver" => ["bell", "slack"]})})

      assert unmarked(html) =~ "Nothing delivers slack now"
      assert Ash.read!(MishkaAutomation.Alert, opts(ctx)) == []

      :ok = plug_in(MishkaAutomation.Alert.Deliver.event(), __MODULE__.SixChats)
      view = open(ctx.admin)
      view |> element("[data-testid=control-new-alert]") |> render_click()

      assert [
               {"bell", false},
               {"card", false},
               {"chat1", false},
               {"chat2", false},
               {"chat3", false}
             ] ++
               _rest = boxes(view, "deliver")

      assert length(boxes(view, "deliver", :all)) == 8
      assert has_element?(view, "#{@deliver} [data-role=gervaz-more-options]", words("+3 more"))

      view
      |> form("#control-alert-form-1-form")
      |> render_submit(%{"form" => alert_values(%{"deliver" => ["bell", "card", "chat6"]})})

      assert [alert] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      assert alert.deliver == ["bell", "card", "chat6"]

      render_async(view)
      view |> element(chip(view, alert)) |> render_click()
      assert unmarked(render(view)) =~ "In their bell, A decision card, Chat 6"
    end

    test "Quiet hours read the window the form holds; Customize opens it and the alert keeps it",
         ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=control-new-alert]") |> render_click()

      assert text(view, @quiet_label) == "Quiet between 22:00 and 07:00"

      [press] = all(view, "[data-testid=automation-toggle-customize]", "phx-click")
      assert press =~ "#control-alert-form-1-form [data-group=quiet_window] details"
      assert has_element?(view, "#control-alert-form-1-form [data-group=quiet_window] details")
      assert all(view, "#control-alert-window input[type=time]", "value") == ["22:00", "07:00"]

      window = %{
        "quiet_from" => "23:30",
        "quiet_to" => "06:00",
        "quiet_days" => ["", "mon", "tue", "wed", "thu", "fri"],
        "quiet_until" => Date.to_iso8601(Date.add(Date.utc_today(), 30))
      }

      view |> form("#control-alert-form-1-form") |> render_change(%{"form" => window})

      until = Localized.date(Date.add(Date.utc_today(), 30), :yMMMd)

      assert text(view, @quiet_label) ==
               "Quiet between 23:30 and 06:00, on weekdays, until #{until}"

      view
      |> form("#control-alert-form-1-form")
      |> render_submit(%{"form" => alert_values(window)})

      assert [alert] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      assert {alert.quiet_from, alert.quiet_to} == {~T[23:30:00], ~T[06:00:00]}
      assert alert.quiet_days == ~w(mon tue wed thu fri)
      assert alert.quiet_until == Date.add(Date.utc_today(), 30)

      render_async(view)
      view |> element(chip(view, alert)) |> render_click()
      assert render(view) =~ "Quiet between 23:30 and 06:00, on weekdays, until #{until}"
    end

    for role <- [:site_admin, :master] do
      test "Quiet hours as #{role}: Customize is the one press that opens the window, and the label follows the switch",
           ctx do
        user =
          case unquote(role) do
            :site_admin -> ctx.admin
            :master -> create_user_with_permissions!(["admin:dashboard:*"])
          end

        view = open(user)
        view |> element("[data-testid=control-new-alert]") |> render_click()

        group = "#control-alert-form-1-form [data-group=quiet_window]"
        switch = "#control-alert-window input[role=switch][data-customizes=quiet_window]"

        # One press: the group draws no heading to open it, only the hidden summary.
        assert has_element?(view, "#{group} summary[data-role=gervaz-group-headless]")
        assert text(view, "#{group} summary") == ""
        refute text(view, group) =~ "Quiet hours"
        assert [_one] = all(view, "[data-testid=automation-toggle-customize]", "phx-click")

        # While the switch is off the press and the group go with it (CSS on the switch), and the
        # label says it tells at any hour; the window the person picked stays in the form.
        assert all(view, group <> " > fieldset", "class") |> hd() =~
                 "data-customizes=quiet\\_window"

        assert all(view, "[data-testid=automation-toggle-customize]", "class") |> hd() =~
                 "peer-checked:block"

        assert has_element?(view, switch)
        assert text(view, @quiet_label) == "Quiet between 22:00 and 07:00"

        window = %{"quiet_from" => "23:30", "quiet_to" => "06:00"}
        view |> form("#control-alert-form-1-form") |> render_change(%{"form" => window})

        view
        |> form("#control-alert-form-1-form")
        |> render_change(%{"form" => %{"quiet" => "false"}})

        assert text(view, @quiet_label) == "No quiet hours: it tells at any hour"
        assert text(view, @quiet_note) =~ "as soon as it goes over its line"
        assert all(view, "#control-alert-window input[type=time]", "value") == ["23:30", "06:00"]

        view
        |> form("#control-alert-form-1-form")
        |> render_change(%{"form" => %{"quiet" => "true"}})

        assert text(view, @quiet_label) == "Quiet between 23:30 and 06:00"
        assert text(view, @quiet_note) =~ "one message in the morning"
      end
    end

    test "An alert with Quiet hours off says it tells at any hour, in its drawer too", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=control-new-alert]") |> render_click()

      view
      |> form("#control-alert-form-1-form")
      |> render_submit(%{"form" => alert_values(%{"quiet" => "false"})})

      assert [alert] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      refute alert.quiet

      render_async(view)
      view |> element(chip(view, alert)) |> render_click()
      assert render(view) =~ "No quiet hours: it tells at any hour"
      refute render(view) =~ "sent in one message after"
    end

    test "Tell offers a site admin only their site's people, each as name, email and site", ctx do
      create_user!(site_id: ctx.site.id, email: "lena.fischer@site.test")
      create_user_with_permissions!(["admin:dashboard:*"], email: "boss@master.test")
      other = create_site!()
      create_user!(site_id: other.id, email: "lena.other@other.test")

      view = open(ctx.admin)
      view |> element("[data-testid=control-new-alert]") |> render_click()
      options = tell_options(view, "e")

      assert "Lena Fischer - lena.fischer@site.test - #{ctx.site.name}" in options
      assert Enum.all?(options, &String.ends_with?(&1, " - " <> ctx.site.name))
      refute Enum.any?(options, &(&1 =~ "boss@master.test" or &1 =~ "other.test"))
    end

    test "Tell asks a master for a site first, then offers its people and the masters", ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"], email: "boss@master.test")
      create_user!(site_id: ctx.site.id, email: "lena.fischer@site.test")
      other = create_site!()
      create_user!(site_id: other.id, email: "lena.other@other.test")

      view = open(master)
      view |> element("[data-testid=control-new-alert]") |> render_click()
      render_async(view)
      assert render(view) =~ "Pick a site first"

      site = "#control-alert-window [id^=search-select-][id$=-site_id]"
      view |> element(site) |> render_hook("relation_focus", %{"filter" => "site_id"})
      render_async(view)

      view
      |> element(site)
      |> render_hook("relation_select", %{
        "filter" => "site_id",
        "id" => ctx.site.id,
        "label" => ctx.site.name
      })

      render_async(view)
      refute render(view) =~ "Pick a site first"
      options = tell_options(view, "e")

      assert "Lena Fischer - lena.fischer@site.test - #{ctx.site.name}" in options
      assert "Boss - boss@master.test - master" in options
      refute Enum.any?(options, &(&1 =~ "other.test"))

      view
      |> form("#control-alert-form-1-form")
      |> render_submit(%{
        "form" => alert_values(%{"site_id" => ctx.site.id, "people" => [master.id]})
      })

      assert [alert] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      assert alert.people == [master.id]
      assert render(view) =~ "watches the log now"
    end

    test "New alert refuses a line or window that is not a whole number in its range", ctx do
      view = open(ctx.admin)
      view |> element("[data-testid=control-new-alert]") |> render_click()

      for {field, value, error} <- [
            {"more_than", "-4", "must be 0 or more"},
            {"more_than", "abc", "must be a number"},
            {"more_than", "2.5", ~r/is invalid|must be a whole number/},
            {"within", "0", "must be 1 or more"},
            {"within", "1441", "must be 1440 or less"}
          ] do
        values =
          Map.put(
            %{
              "name" => "Probe",
              "source" => "step",
              "level" => "error",
              "more_than" => "1",
              "within" => "10"
            },
            field,
            value
          )

        html = view |> form("#control-alert-form-1-form") |> render_submit(%{"form" => values})

        assert html =~ error, "#{field} = #{inspect(value)} should say #{inspect(error)}"
        assert Ash.read!(MishkaAutomation.Alert, opts(ctx)) == []
      end
    end

    test "Undo after Delete makes the alert again as it was, muted and snoozed", ctx do
      until = DateTime.add(DateTime.utc_now(), 1, :hour)
      alert = Ash.Seed.update!(alert!(ctx), %{muted: true, snoozed_until: until})
      view = open(ctx.admin)
      ref = watch_telemetry([Index.read_event()])

      view |> element(chip(view, alert)) |> render_click()
      view |> element("[data-testid=control-alert-delete]") |> render_click()
      render_submit(view, "question_confirm", %{})
      await_alerts(ref, ctx, 0)

      view |> element("[data-role=gervaz-toast-undo]") |> render_click()
      await_alerts(ref, ctx, 1)

      assert [back] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      assert back.muted
      assert DateTime.compare(back.snoozed_until, DateTime.truncate(until, :second)) != :lt
      assert text(view, chip(view, back) <> " [data-role=count]") == "muted"
    end

    test "a chip counts its matching lines and turns red over its line", ctx do
      over = alert!(ctx, %{contains: "401"})
      under = alert!(ctx, %{name: "Timeouts", contains: "timeout", more_than: 5})
      failed_lines!(ctx, 3)
      failed_lines!(ctx, 2, "A timeout of the shop")

      view = open(ctx.admin)

      assert unmarked(text(view, "[data-testid=control-alerts-text]")) ==
               "2 alerts watch this log"

      assert unmarked(text(view, chip(view, over) <> " [data-role=count]")) == "3 now"
      assert has_element?(view, chip(view, over) <> "[data-hot=true]")
      assert unmarked(text(view, chip(view, under) <> " [data-role=count]")) == "2 now"
      assert has_element?(view, chip(view, under) <> "[data-hot=false]")
    end

    test "its drawer mutes, snoozes and wakes it, and keeps the log to its rule", ctx do
      alert = alert!(ctx, %{contains: "401", within: 120})
      view = open(ctx.admin)

      view |> element(chip(view, alert)) |> render_click()
      assert unmarked(render(view)) =~ "Its rule"

      view |> element("[data-testid=control-alert-mute]") |> render_click()
      render_async(view)
      assert unmarked(text(view, chip(view, alert) <> " [data-role=count]")) == "muted"
      assert Ash.get!(MishkaAutomation.Alert, alert.id, opts(ctx)).muted

      view |> element("[data-testid=control-alert-mute]") |> render_click()
      render_async(view)
      refute Ash.get!(MishkaAutomation.Alert, alert.id, opts(ctx)).muted

      view |> element("[data-testid=control-alert-snooze-hour]") |> render_click()
      render_async(view)
      assert unmarked(text(view, chip(view, alert) <> " [data-role=count]")) == "snoozed"

      view |> element("[data-testid=control-alert-wake]") |> render_click()
      render_async(view)
      assert unmarked(text(view, chip(view, alert) <> " [data-role=count]")) == "0 now"

      view |> element("[data-testid=control-alert-show]") |> render_click()
      to = assert_patch(view)
      params = to |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
      assert params == %{"level" => "error", "source" => "step", "q" => "401", "window" => "day"}
    end

    test "Delete asks first, and Undo on its toast makes the alert again", ctx do
      alert = alert!(ctx)
      view = open(ctx.admin)
      ref = watch_telemetry([Index.read_event()])

      view |> element(chip(view, alert)) |> render_click()
      view |> element("[data-testid=control-alert-delete]") |> render_click()
      assert Ash.read!(MishkaAutomation.Alert, opts(ctx)) != []

      render_submit(view, "question_confirm", %{})
      await_alerts(ref, ctx, 0)
      assert Ash.read!(MishkaAutomation.Alert, opts(ctx)) == []
      assert alert_names(view) == []

      send(
        view.pid,
        {:toast_undo,
         {:alert_back,
          Map.take(alert, [
            :name,
            :source,
            :level,
            :contains,
            :more_than,
            :within,
            :people,
            :quiet
          ]), ctx.site.id}}
      )

      await_alerts(ref, ctx, 1)
      assert [back] = Ash.read!(MishkaAutomation.Alert, opts(ctx))
      assert back.name == alert.name
      assert alert_names(view) == [back.id]
    end

    test "New alert's Tell chip names the person on the page, with their address and site: a site admin and a master in one site; a master on All sites picks a site first",
         ctx do
      master = create_user_with_permissions!(["admin:dashboard:*"])
      in_one_site = create_user_with_permissions!(["admin:dashboard:*"])
      :ok = MishkaCmsCore.Accounts.AdminSite.keep(in_one_site, ctx.site.id)

      for user <- [ctx.admin, in_one_site] do
        view = open(user)
        view |> element("[data-testid=control-new-alert]") |> render_click()

        assert [chip] =
                 view
                 |> render()
                 |> LazyHTML.from_fragment()
                 |> LazyHTML.query(
                   "#control-alert-window [data-role=gervaz-multi-selected] > span"
                 )
                 |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

        assert chip == MishkaAutomationWeb.Pickers.person_label(user, %{current_user: user}),
               inspect(user.email)

        assert chip =~ " - #{user.email} - "
      end

      view = open(master)
      view |> element("[data-testid=control-new-alert]") |> render_click()
      assert render(view) =~ "Pick a site first"
    end

    test "a site admin sees only their site's alerts; a master on All sites sees every site's",
         ctx do
      ours = alert!(ctx)
      other = create_site!(name: "elsewhere")

      other_admin =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

      theirs = alert!(%{site: other, admin: other_admin}, %{name: "Theirs"})

      view = open(ctx.admin)
      assert alert_names(view) == [ours.id]
      refute has_element?(view, "[data-testid=control-alert-chip] [data-role=site]")

      master = create_user_with_permissions!(["admin:dashboard:*"])
      view = open(master)
      assert MapSet.new(alert_names(view)) == MapSet.new([ours.id, theirs.id])
      assert unmarked(text(view, chip(view, theirs) <> " [data-role=site]")) == "· elsewhere"

      view |> element(chip(view, theirs)) |> render_click()
      assert unmarked(render(view)) =~ "An alert on the log of elsewhere"
      assert unmarked(render(view)) =~ "Made by"
      refute unmarked(render(view)) =~ "Made by someone who left"

      view |> element("[data-testid=control-new-alert]") |> render_click()
      assert has_element?(view, "#control-alert-window [role=combobox][phx-value-filter=site_id]")
    end
  end

  describe "a read that does not come back" do
    # Holds every Ash read of a LiveView task (`start_async/3`) until the test ends that task: it
    # lets go of the page (a task is linked to it) and dies, so the page reads the exit a timeout
    # or a crash gives. Each held task sends its pid.
    defp hold_reads! do
      test = self()
      id = "control-hold-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        id,
        [:ash, :mishka_automation, :read, :start],
        fn _event, _measurements, _meta, _config ->
          if match?({Phoenix.LiveView.Async, _fun, _arity}, Process.get(:"$initial_call")) do
            send(test, {:held_read, self()})

            receive do
              :end ->
                {:links, links} = Process.info(self(), :links)
                Enum.each(links, &Process.unlink/1)
                Process.exit(self(), :kill)
            end
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)
      id
    end

    defp end_held! do
      assert_receive {:held_read, task}
      ref = Process.monitor(task)
      send(task, :end)
      assert_receive {:DOWN, ^ref, :process, ^task, :killed}
    end

    test "the first read and the log say so, and Try again reads them", ctx do
      ran!(ctx, workflow!(ctx, "Weekly digest"))
      id = hold_reads!()
      {:ok, view, _html} = live(log_in(build_conn_for_host(), ctx.admin), @path)

      log =
        capture_log(fn ->
          end_held!()
          end_held!()
          render(view)
        end)

      assert log =~ "The Control room could not read its vital signs and map"
      assert log =~ "The Control room could not read its log"

      assert has_element?(view, "[data-testid=control-read-error]", "could not be read")
      assert has_element?(view, "[data-testid=control-log-error]", "could not be read")
      refute has_element?(view, "[data-testid=control-loading]")
      refute has_element?(view, "[data-testid=control-log-loading]")

      :telemetry.detach(id)
      view |> element("[data-testid=control-read-error-retry]") |> render_click()
      view |> element("[data-testid=control-log-error-retry]") |> render_click()
      render_async(view)

      refute has_element?(view, "[data-testid=control-read-error]")
      refute has_element?(view, "[data-testid=control-log-error]")
      assert has_element?(view, "[data-testid=control-vitals]")
      assert lines(view) != []
    end

    test "each choice of Done by keeps its own lines, in the address and in the list", ctx do
      run = ran!(ctx, workflow!(ctx, "Weekly digest"))

      written = %{
        "engine" => %{kind: "log", run_id: run.id, message: "Written by the engine"},
        "agent" => %{kind: "agent_log", run_id: run.id, message: "Written by an agent"},
        "system" => %{kind: "swept", run_id: nil, message: "Written by the system"}
      }

      for {_who, line} <- written do
        line
        |> Map.merge(%{site_id: ctx.site.id, at: DateTime.utc_now()})
        |> then(&Ash.Seed.seed!(RunEvent, &1))
      end

      for who <- Log.writers() do
        view = open(ctx.admin)
        view |> form("#control-log-filters form", %{"by" => who}) |> render_change()
        assert view |> assert_patch() |> URI.parse() |> Map.fetch!(:query) =~ "by=#{who}"
        render_async(view)

        for {writer, %{message: message}} <- written do
          assert has_element?(view, "[data-testid=control-log]", message) == (writer == who)
        end
      end
    end

    test "Load older events widens the window, up to seven days", ctx do
      run = ran!(ctx, workflow!(ctx, "Weekly digest"))

      for {words, hours} <- [{"Yesterday evening", 5}, {"Some days ago", 72}] do
        Ash.Seed.seed!(RunEvent, %{
          site_id: ctx.site.id,
          run_id: run.id,
          kind: "log",
          message: words,
          at: DateTime.add(DateTime.utc_now(), -hours, :hour)
        })
      end

      view = open(ctx.admin)
      log = "[data-testid=control-log]"
      refute has_element?(view, log, "Yesterday evening")

      for {title, window, now, not_yet} <- [
            {"Load the last 24 hours", "day", "Yesterday evening", "Some days ago"},
            {"Load the last 7 days", "week", "Some days ago", nil}
          ] do
        view |> element("[data-testid=control-log-older][title='#{title}']") |> render_click()
        assert view |> assert_patch() |> URI.parse() |> Map.fetch!(:query) =~ "window=#{window}"
        render_async(view)
        assert has_element?(view, log, now)
        if not_yet, do: refute(has_element?(view, log, not_yet))
      end

      refute has_element?(view, "[data-testid=control-log-older]")
    end

    test "Show 40 more that does not come back keeps the lines, and Try again adds them", ctx do
      run = ran!(ctx, workflow!(ctx, "Weekly digest"))

      for n <- 1..45 do
        Ash.Seed.seed!(RunEvent, %{
          site_id: ctx.site.id,
          run_id: run.id,
          kind: "log",
          message: "Line #{n}"
        })
      end

      view = open(ctx.admin)
      shown = length(lines(view))
      assert shown == 40

      id = hold_reads!()

      log =
        capture_log(fn ->
          view |> element("[data-testid=control-log-more]") |> render_click()
          end_held!()
          render(view)
        end)

      assert log =~ "could not read its older events"

      assert has_element?(
               view,
               "[data-testid=control-more-error]",
               "What you see is still correct."
             )

      assert length(lines(view)) == shown

      :telemetry.detach(id)
      view |> element("[data-testid=control-more-error-retry]") |> render_click()
      render_async(view)

      refute has_element?(view, "[data-testid=control-more-error]")
      assert length(lines(view)) > shown
    end
  end
end
