# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.SamplesTest.BlogPostFields do
  @moduledoc false
  @fields ~w(id title subtitle slug content excerpt status published_at language site_id)
  @entries [
    %{
      key: "blog:post:published",
      label: "A blog post is published (any way)",
      fields: Enum.map(@fields, &"post.#{&1}")
    },
    %{
      key: "document:section:any_create",
      label: "Section: created (any way)",
      fields: ~w(id title slug content language site_id)
    }
  ]

  def call(%{events: events} = data), do: {:reply, %{data | events: events ++ @entries}}
end

defmodule MishkaAutomation.Dev.SamplesTest do
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  require Ash.Query

  alias MishkaAutomation.Dev.{Samples, SampleWorkflows}
  alias MishkaAutomation.Dev.SamplesTest.BlogPostFields
  alias MishkaAutomation.{LevelChange, Project, Run, StepType, Version, Wait, Workflow}
  alias MishkaAutomation.Workflow.Trust

  @small [many: 2, history: 3]

  # The light samples of the clear test's site: every sample workflow, without its older runs.
  @light [many: 2, history: 0]

  # The seeds run once, for the whole module (`module_sandbox/0`): each runs every sample run
  # through the engine, many seconds each time. The tests read the site seeded with `@small`;
  # only "a second seed adds nothing" seeds it again, and that seed adds no row. The clear test's
  # site is seeded, cleared and seeded again here, and the site of the owner's own rule seeded
  # twice, with `@light`; their tests read what each step left, so no test writes rows another
  # reads.
  #
  # A seed of a new site is kept out of the tests themselves: `setup_all` has no time limit, and a
  # test stopped at its limit in the middle of a query takes the module's one connection with it,
  # so every test after it fails too.
  #
  # The suite asks for runs of one day before a workflow goes up a level. The seed runs under the days a
  # site asks for as shipped, or a sample a site refuses would pass here.
  setup_all do
    context = module_sandbox()
    rule = Application.fetch_env!(:mishka_automation, Trust)
    Application.put_env(:mishka_automation, Trust, Keyword.delete(rule, :spread_days))
    on_exit(fn -> Application.put_env(:mishka_automation, Trust, rule) end)

    # The services of the samples have no address, as on a site; a step runs in a process of its own.
    Req.Test.set_req_test_to_shared()
    on_exit(fn -> Req.Test.set_req_test_to_private() end)
    Req.Test.stub(StepType.Net, &Req.Test.transport_error(&1, :nxdomain))
    master = create_user_with_permissions!(["admin:dashboard:*"])
    site = create_site!()
    {made, log} = with_log(fn -> Samples.seed(site.id, master, @small) end)
    {cleared, _log} = with_log(fn -> clear_and_seed_again(master) end)
    {ruled, _log} = with_log(fn -> seed_twice_over_a_rule(master) end)
    seeded = %{site: site, made: made, log: log, cleared: cleared, ruled: ruled, master: master}

    Map.merge(context, seeded)
  end

  # A site whose owner never allows a tool before the samples come, seeded twice.
  defp seed_twice_over_a_rule(master) do
    site = create_site!()
    rule = "installer:library:uninstall"

    {:ok, own} =
      MishkaAutomation.block_step(rule, "Our own reason.", actor: master, tenant: site.id)

    [first, second] = for _again <- 1..2, do: Samples.seed(site.id, master, @light).workflows

    %{site: site, rule: rule, own: own, first: first, second: second}
  end

  # A site with the light samples and a workflow of its own, cleared and seeded again: what it
  # held before, after `clear/2` and after the second seed. No other test reads it after, so
  # "Knowledge check" runs on it.
  defp clear_and_seed_again(master) do
    site = create_site!()
    ctx = %{site: site}
    opts = [actor: master, tenant: site.id]
    Samples.seed(site.id, master, @light)
    project = create_project!(Keyword.put(opts, :name, "Elsewhere"))
    other = create_workflow!(%{project_id: project.id, name: "Not a sample"}, opts)
    before = %{workflows: map_size(workflows(ctx)), cards: cards(site)}
    removed = Samples.clear(site.id, @light)
    left = %{names: Map.keys(workflows(ctx)), cards: cards(site)}
    made = Samples.seed(site.id, master, @light).workflows

    again = %{
      workflows: map_size(workflows(ctx)),
      cards: cards(site),
      other: workflows(ctx)["Not a sample"].id
    }

    %{
      site: site,
      other: other,
      before: before,
      removed: removed,
      left: left,
      made: made,
      again: again
    }
  end

  defp cards(site), do: Ash.count!(Wait, tenant: site.id, authorize?: false)

  defp workflows(ctx) do
    Workflow
    |> Ash.Query.load([:shown_state, :run_count])
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Map.new(&{&1.name, &1})
  end

  defp runs(ctx, name) do
    workflow = workflows(ctx)[name]

    Run
    |> Ash.Query.filter(workflow_id == ^workflow.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.Query.load([:shown_state])
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  defp steps(ctx, run), do: step_runs(run, tenant: ctx.site.id, authorize?: false)

  test "an empty site gets its samples with no warning", ctx do
    assert %{workflows: [_first | _rest]} = ctx.made
    assert ctx.log == ""
  end

  test "a waiting level card has every line its gate needs on record, so Approve can be tried",
       ctx do
    cards =
      Wait
      |> Ash.Query.filter(purpose == :level and state == :open)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    ready =
      for %{decision: %{"workflow_id" => id} = d} = card <- cards,
          %{evidence: evidence} <- [
            Workflow
            |> Ash.Query.filter(id == ^id)
            |> Ash.Query.load(:evidence)
            |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
          ],
          Trust.missing(
            evidence,
            d["evidence"],
            Trust.rule(ctx.site.id),
            d["to"] || 2
          ) == [],
          do: card

    assert ready != [], "no waiting level card can be approved"
    assert length(ready) < length(cards), "every waiting level card can be approved"
  end

  @tag :capture_log
  test "every state the pages draw has a workflow, and a second seed adds nothing", ctx do
    assert Enum.take(ctx.made.workflows, 18) == SampleWorkflows.names()
    assert length(ctx.made.workflows) == 34

    states = Map.new(workflows(ctx), fn {name, workflow} -> {name, workflow.shown_state} end)

    assert Map.take(states, SampleWorkflows.names()) == %{
             "Fix an issue" => :failing,
             "Publish a post from a URL" => :waiting,
             "Refund helper" => :waiting,
             "Nightly CVE check" => :running,
             "Share a published post" => :healthy,
             "Moderate new comments" => :healthy,
             "Stock sync" => :running,
             "Changelog writer" => :failing,
             "Weekly site audit" => :paused,
             "Translate new docs pages" => :draft,
             "Welcome email" => :healthy,
             "Old newsletter signup" => :archived,
             "Open an issue from a ticket" => :healthy,
             "Tell the team on Telegram" => :healthy,
             "Read the billing totals" => :draft,
             "Remove unused libraries" => :healthy,
             "Route a payment event" => :healthy,
             "Knowledge check" => :healthy
           }

    counts = Map.new(workflows(ctx), fn {name, workflow} -> {name, workflow.run_count} end)
    healths = connections(ctx)
    signals = Ash.count!(MishkaAutomation.Signal, tenant: ctx.site.id, authorize?: false)
    calls = Ash.count!(MishkaAutomation.ConnectionCall, tenant: ctx.site.id, authorize?: false)

    projects = Ash.read!(Project, tenant: ctx.site.id, authorize?: false)
    assert Samples.seed(ctx.site.id, ctx.master, @small) == %{workflows: []}
    assert length(Ash.read!(Project, tenant: ctx.site.id, authorize?: false)) == length(projects)
    assert Map.new(workflows(ctx), fn {name, w} -> {name, w.run_count} end) == counts
    assert connections(ctx) == healths
    assert Ash.count!(MishkaAutomation.Signal, tenant: ctx.site.id, authorize?: false) == signals

    assert Ash.count!(MishkaAutomation.ConnectionCall, tenant: ctx.site.id, authorize?: false) ==
             calls

    assert_people_states(ctx)
  end

  test "the Knowledge eval suite asks at least twenty questions of the seeded notes, reading as the master",
       ctx do
    {:ok, suite} = MishkaAutomation.Knowledge.Eval.suite(ctx.site.id)
    assert suite.reader_id == ctx.master.id

    cases =
      MishkaAutomation.EvalCase
      |> Ash.Query.filter(suite_id == ^suite.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert length(cases) >= 20

    ids =
      MishkaAutomation.KnowledgeNote
      |> Ash.Query.select([:id])
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> MapSet.new(& &1.id)

    asked = fn %{expect: [%{"check" => "knowledge.found_within", "options" => options}]} ->
      Enum.map(options["any_of"], & &1["note_id"])
    end

    assert Enum.all?(cases, &(asked.(&1) != [] and MapSet.subset?(MapSet.new(asked.(&1)), ids)))

    assert [_rules, _style | _rest] =
             asked.(Enum.find(cases, &(&1.name == "Replies under posts")))
  end

  # Recorded on the runner Knowledge had of its own, before its suite moved to the generic one
  # (#328): the place each question's note came at, where it was not the first. Notes that answer a
  # question equally well ("Money back time", and five for "Parcel day") stand in the order they
  # were kept, whichever was indexed first.
  @recorded %{
    "Agency sites" => [2],
    "Money back time" => [3],
    "Parcel day" => [3],
    "Talk to a person" => [nil]
  }

  test "the seeded suite gives every question the place it had before the generic runner", ctx do
    MishkaAutomation.Test.Knowledge.index!(ctx.site)
    {:ok, suite} = MishkaAutomation.Knowledge.Eval.suite(ctx.site.id)
    assert suite.asked_at, "the seed asks its first run"
    run = MishkaAutomation.Test.KnowledgeEval.run!(suite)

    assert %{state: :done, failure: nil, passed: true, cases: 29, passing: 28, worse: 0} = run
    assert %{about: %{"mode" => "words"}, no_result: 0, unsteady: 0} = run

    ranks = MishkaAutomation.Test.KnowledgeEval.ranks(run)

    for numbers <- [ranks, ranks["memories"]["all"]] do
      assert_in_delta numbers["recall_3"], 0.9655, 0.0001
      assert_in_delta numbers["recall_10"], 0.9655, 0.0001
      assert_in_delta numbers["mrr"], 0.9052, 0.003
    end

    assert Map.keys(ranks["memories"]) == ["all"]

    for {name, result} <- MishkaAutomation.Test.KnowledgeEval.results(run) do
      rank = MishkaAutomation.Test.Evals.verdict(result).evidence["rank"]
      assert rank in Map.get(@recorded, name, [1]), "#{name} came at #{inspect(rank)}"
      assert {name, result.state} == {name, if(rank, do: :pass, else: :fail)}
    end
  end

  test "Knowledge check runs green on a fresh seed: it finds the editor's release note and keeps what it found",
       ctx do
    site = ctx.cleared.site
    MishkaAutomation.Test.Knowledge.index!(site)

    workflow =
      Workflow
      |> Ash.Query.filter(name == "Knowledge check")
      |> Ash.read_one!(tenant: site.id, authorize?: false)

    run = start_run!(%{workflow_id: workflow.id}, actor: ctx.master, tenant: site.id)
    :ok = drain()
    run = Ash.get!(Run, run.id, tenant: site.id, authorize?: false)

    assert run.state == :succeeded

    assert %{"outcome" => "found", "output" => %{"hits" => hits}} =
             run.data["steps"]["find_release"]

    assert "Voice note from the editor, written out" in Enum.map(hits, & &1["title"])
    assert run.data["steps"]["keep_found"]["outcome"] == "saved"

    assert %{state: :needs_approval, added_through: :workflow, workflow_id: workflow_id} =
             MishkaAutomation.KnowledgeNote
             |> Ash.Query.filter(added_in_run_id == ^run.id)
             |> Ash.read_one!(tenant: site.id, authorize?: false)

    assert workflow_id == workflow.id
  end

  test "a month of spend counts against the sample workflows, under the site's budgets and each owner's",
       ctx do
    lines = Ash.read!(MishkaAutomation.UsageDay, tenant: ctx.site.id, authorize?: false)
    assert lines != []
    assert lines |> MapSet.new(& &1.day) |> MapSet.size() == 30
    assert Enum.all?(lines, &(&1.workflow_id && &1.person_id))

    budgets = Ash.read!(MishkaAutomation.Budget, tenant: ctx.site.id, authorize?: false)

    assert [{:day, 20}, {:month, 600}] =
             budgets
             |> Enum.filter(&(&1.scope == :site))
             |> Enum.map(&{&1.period, Decimal.to_integer(&1.cap)})
             |> Enum.sort()

    owners =
      MishkaCmsCore.Accounts.User
      |> Ash.Query.filter(id in ^Enum.map(lines, & &1.person_id) and site_id == ^ctx.site.id)
      |> Ash.read!(authorize?: false, tenant: nil)
      |> MapSet.new(& &1.id)

    people = Enum.filter(budgets, &(&1.scope == :person))
    assert MapSet.size(owners) > 0
    assert MapSet.new(people, & &1.scope_id) == owners
    assert Enum.all?(people, &(&1.period == :month and Decimal.equal?(&1.cap, 40)))

    assert Decimal.gt?(
             MishkaAutomation.Spend.spent(
               ctx.site.id,
               :site,
               Date.range(Date.add(Date.utc_today(), -40), Date.add(Date.utc_today(), 2))
             ),
             0
           )

    states =
      MishkaAutomation.Budget
      |> Ash.Query.for_read(:rows, %{}, actor: ctx.master, tenant: ctx.site.id)
      |> Ash.read!(actor: ctx.master, tenant: ctx.site.id)
      |> Enum.filter(&(&1.scope == :workflow))
      |> Enum.map(&MishkaAutomationWeb.Trust.Budgets.Cells.row(&1, nil).state)
      |> Enum.sort()

    assert states == [:held, :near_limit, :on_track]
    assert Enum.count(budgets, &(&1.scope == :project)) == 1

    # A second run reads what is there and writes no call again: a person waits for the seed.
    queries = :telemetry_test.attach_event_handlers(self(), [[:mishka_automation, :repo, :query]])
    assert MishkaAutomation.Dev.SpendSamples.seed(ctx.site.id, ctx.master) == 0
    :telemetry.detach(queries)

    refute_received {_event, ^queries, _times,
                     %{source: "mishka_automation_usages", query: "INSERT" <> _values}}

    assert length(Ash.read!(MishkaAutomation.Budget, tenant: ctx.site.id, authorize?: false)) ==
             length(budgets)
  end

  test "the blocklist names tools the site has, and refuses every run of Remove unused libraries",
       ctx do
    patterns =
      MishkaAutomation.BlockRule
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.pattern)

    assert Enum.sort(patterns) == Enum.sort(Enum.map(SampleWorkflows.block_rules(), & &1.pattern))
    assert MishkaAutomation.Tools.of("installer:library:uninstall").missing? == false

    runs = runs(ctx, "Remove unused libraries")
    assert runs != []

    for run <- runs do
      assert run.state == :cancelled
      blocked = ctx |> steps(run) |> Enum.find(&(&1.step_id == "tool_uninstall"))

      assert {blocked.blocked_by, blocked.tool} ==
               {"installer:library:uninstall", "installer:library:uninstall"}
    end
  end

  test "a site that never allows the tool before the samples come keeps its rule, twice over",
       ctx do
    %{site: site, rule: rule, own: %{id: own_id}, first: first, second: second} = ctx.ruled

    assert "Tell the team on Telegram" in first
    refute "Remove unused libraries" in first
    assert second == []

    rules = Ash.read!(MishkaAutomation.BlockRule, tenant: site.id, authorize?: false)
    assert [%{id: ^own_id, why: "Our own reason."}] = Enum.filter(rules, &(&1.pattern == rule))
    assert length(rules) == length(SampleWorkflows.block_rules())
  end

  test "a sample started by a post or a docs page reads only fields that event hands" do
    :ok = plug_in(MishkaAutomation.Events.trigger_events(), BlogPostFields)

    for %{draft: %{"triggers" => [%{"type" => "event"}]} = draft} = spec <-
          SampleWorkflows.all(%{}, 36) do
      refused =
        case MishkaAutomation.Workflow.Draft.definition(draft) do
          {:ok, _definition} -> []
          {:error, errors} -> Enum.filter(errors, &(&1[:rule] == "input_field"))
        end

      assert {spec.name, refused} == {spec.name, []}
    end
  end

  # People: a role whose cards are not sent, and a person removed with their role kept, once.
  defp assert_people_states(ctx) do
    members =
      MishkaAutomation.ProjectMember
      |> Ash.Query.load(project: [:name])
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [%{project: %{name: "Support"}, role: :runner}] =
             Enum.reject(members, & &1.may_answer)

    assert [removal] = Ash.read!(MishkaAutomation.Removal, tenant: ctx.site.id, authorize?: false)
    assert [%{"role" => "editor"}] = removal.roles
    refute Enum.any?(members, &(&1.user_id == removal.user_id))
  end

  @tag :capture_log
  test "Route a payment event runs in memory, on a site the seed turned memory runs on for",
       ctx do
    workflow = workflows(ctx)["Route a payment event"]

    assert MishkaAutomation.Memory.on?(ctx.site.id)
    assert workflow.live_mode == :memory
    assert runs(ctx, "Route a payment event") == []

    version = Ash.get!(Version, workflow.live_version_id, tenant: ctx.site.id, authorize?: false)
    assert version.definition["limits"]["run_mode"] == "memory"
  end

  test "the levels of Trust and budgets: raised, refused, dropped by itself, lowered and asked",
       ctx do
    levels = Map.new(workflows(ctx), fn {name, workflow} -> {name, workflow.level} end)

    assert Map.take(levels, [
             "Translate search terms",
             "Index failed payments",
             "Summarize newsletter signups",
             "Draft new products",
             "Refund small orders",
             "Tag new comments"
           ]) == %{
             "Translate search terms" => 3,
             "Index failed payments" => 4,
             "Summarize newsletter signups" => 2,
             "Draft new products" => 1,
             "Refund small orders" => 2,
             "Tag new comments" => 1
           }

    kinds =
      LevelChange
      |> Ash.Query.load(:workflow)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.reject(&(&1.kind == :created))
      |> Enum.map(&{&1.workflow.name, &1.kind, &1.by_id == nil})

    assert {"Summarize newsletter signups", :dropped, true} in kinds
    assert {"Refund small orders", :refused, false} in kinds
    assert {"Draft new products", :dropped, false} in kinds
    assert Enum.count(kinds, &match?({"Index failed payments", :raised, false}, &1)) == 2

    assert days_between_raises(ctx, "Index failed payments") >=
             Trust.rule(ctx.site.id).spread_days

    asking =
      MishkaAutomation.Wait
      |> Ash.Query.filter(purpose == :level and state == :open)
      |> Ash.Query.load(:workflow)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.workflow.name)
      |> Enum.sort()

    assert asking == ["Publish product pages", "Tag new comments", "Weekly link check"]
  end

  # The days with a run between the first raise of the workflow `name` and its second.
  defp days_between_raises(ctx, name) do
    assert [first, second] =
             LevelChange
             |> Ash.Query.filter(workflow.name == ^name and kind == :raised)
             |> Ash.Query.sort(:inserted_at)
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
             |> Enum.map(& &1.inserted_at)

    ctx
    |> runs(name)
    |> Enum.filter(
      &(DateTime.after?(&1.inserted_at, first) and DateTime.before?(&1.inserted_at, second))
    )
    |> Enum.uniq_by(&DateTime.to_date(&1.inserted_at))
    |> length()
  end

  @tag :capture_log
  test "the connections cover every health the Settings page draws, refused at its last use",
       ctx do
    healths = connections(ctx)

    assert map_size(healths) == length(SampleWorkflows.connections())
    assert healths["Warehouse API"] == :refused
    assert healths["Internal billing API"] == :paused
    assert healths["Slack workspace"] == :ends_soon
    assert healths["Anthropic key"] == :untested
    assert healths["Telegram bot"] == :ok

    [refused] =
      MishkaAutomation.Connection
      |> Ash.Query.filter(name == "Warehouse API")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert refused.last_used_at == refused.refused_at
  end

  @tag :capture_log
  test "the connections a workflow names are used by it, with their calls over the last day",
       ctx do
    used =
      MishkaAutomation.Connection
      |> Ash.Query.load(:used_by)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Map.new(&{to_string(&1.name), &1})

    assert used["GitHub · mishka-group"].used_by == 1
    assert used["Telegram bot"].used_by == 1
    assert used["Internal billing API"].used_by == 1
    assert used["Warehouse API"].used_by == 0

    github = MishkaAutomation.Connection.Calls.page(used["GitHub · mishka-group"], "all")
    assert length(github.calls) == 20
    assert github.more?

    assert MishkaAutomation.ConnectionCall
           |> Ash.Query.filter(source == :test)
           |> Ash.count!(tenant: ctx.site.id, authorize?: false) == 1

    numbers = MishkaAutomation.Connection.Calls.numbers(used["GitHub · mishka-group"])
    assert Enum.sum_by(numbers.bars, &(elem(&1, 0) + elem(&1, 1))) == 29

    next_hour = DateTime.add(numbers.first_hour, 24, :hour)
    late = MishkaAutomation.Connection.Calls.numbers(used["GitHub · mishka-group"], next_hour)
    assert Enum.sum_by(late.bars, &(elem(&1, 0) + elem(&1, 1))) == 29

    assert %{calls: [_ | _]} =
             MishkaAutomation.Connection.Calls.page(used["GitHub · mishka-group"], "bad")
  end

  defp connections(ctx) do
    MishkaAutomation.Connection
    |> Ash.Query.load(:health)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    |> Map.new(&{to_string(&1.name), &1.health})
  end

  test "clear removes only the samples, and a seed after it makes each once again", ctx do
    %{before: before, left: left, again: again} = ctx.cleared

    assert before.cards > 0
    assert ctx.cleared.removed == 34
    assert left.names == ["Not a sample"]
    assert left.cards == 0

    assert length(ctx.cleared.made) == 34
    assert again.workflows == before.workflows
    assert again.cards == before.cards
    assert again.other == ctx.cleared.other.id
  end

  @tag :capture_log
  test "the runs carry loops, retries, a for-each, a start again, a stop, a sandbox and dates",
       ctx do
    assert workflows(ctx)["Fix an issue"].level == 1

    sent_back = ctx |> runs("Publish a post from a URL") |> List.last()
    assert Enum.any?(steps(ctx, sent_back), &(&1.step_id == "ai_write" and &1.visit == 2))

    assert Enum.map(runs(ctx, "Refund helper"), & &1.shown_state) ==
             [:ok, :asked, :ok, :asked, :wait, :wait]

    looped = ctx |> runs("Share a published post") |> List.last()
    assert Enum.count(steps(ctx, looped), &(&1.step_id == "ai_write")) == 3

    each = ctx |> runs("Moderate new comments") |> List.last()

    assert Enum.any?(
             steps(ctx, each),
             &(&1.branches_total == 3 and &1.branches_ok == 3)
           )

    retried = ctx |> runs("Stock sync") |> List.last()
    assert retried.shown_state == :timer
    assert retried.data["attempts"]["fetch"] == 2

    [_, _, _, failed, again] = runs(ctx, "Changelog writer")
    assert again.restarted_from_id == failed.id
    assert again.from_step_id == "ai_entry"
    assert Enum.count(steps(ctx, again), &(&1.state == :kept)) == 2

    assert :sandbox in Enum.map(runs(ctx, "Welcome email"), & &1.shown_state)

    workflow = workflows(ctx)["Fix an issue"]
    [oldest | _] = all = runs(ctx, "Fix an issue")
    newest = List.last(all)
    now = DateTime.utc_now()

    assert DateTime.diff(now, oldest.inserted_at, :day) in 4..14
    assert DateTime.diff(now, newest.inserted_at, :minute) < 10

    versions =
      Version
      |> Ash.Query.filter(workflow_id == ^workflow.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert [_, _, _, _, _] = versions
    live = Enum.max_by(versions, & &1.number)
    refute live.definition["meta"]["description"] =~ "(v"
    assert length(live.definition["steps"]) == 8
    assert Enum.all?(versions, &(&1.published_by_id == workflow.owner_id))

    owner = Ash.get!(MishkaCmsCore.Accounts.User, workflow.owner_id, authorize?: false)
    assert MishkaAutomation.People.display(owner.email) == "Owen Ward"
    assert Enum.all?(versions, &(DateTime.compare(&1.published_at, oldest.inserted_at) == :lt))
  end

  test "every open card moved back has its one expire job at its new end", ctx do
    worker = inspect(MishkaAutomation.Engine.Workers.Expire)

    # A request to go up is no run's card: the `:expire` trigger's minute sweep ends it.
    cards =
      Wait
      |> Ash.Query.filter(
        state == :open and kind == :decision and purpose != :level and not is_nil(until)
      )
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    assert Enum.any?(cards, &(DateTime.diff(DateTime.utc_now(), &1.inserted_at, :minute) > 10))

    for card <- cards do
      jobs =
        MishkaAutomation.Repo.query!(
          "SELECT scheduled_at FROM oban_jobs WHERE worker = $1 AND state = 'scheduled' AND args->'primary_key'->>'id' = $2",
          [worker, card.id]
        )

      assert [[at]] = jobs.rows
      assert DateTime.compare(DateTime.from_naive!(at, "Etc/UTC"), card.until) == :eq
    end
  end
end
