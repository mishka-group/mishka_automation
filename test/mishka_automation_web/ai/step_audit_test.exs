# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.StepAuditTest do
  @moduledoc """
  What the workflow editor's Audit says about AI steps (`MishkaAutomationWeb.AI.StepAudit`, #266), on
  `builder:audit:checks`: a model with no key, a judge that grades its own work, a prompt
  with nothing from the run in it, an agent with no most cost, a tool card nobody may answer, an
  approval nobody can answer, an agent a start from outside reaches whose tools change something with nobody asked (#293), a start from outside no budget holds (#290), and the reads
  they take.
  """
  # The stand-in's provider kind is a plugin on a global event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Spend, only: [budget!: 2]

  alias MishkaAutomation.Hub.Rules.Kept
  alias MishkaAutomation.Settings.{SiteLimits, StandIns}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Tools
  alias MishkaAutomationWeb.AI.StepAudit
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Builder.Events
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    prices = Map.new(["stand-in-small", "stand-in-large"], &{&1, {1, 5}})
    %{models: models, provider: provider} = provider!(ctx, stand_in, prices: prices)
    workflow = create_workflow!(%{project_id: ctx.project.id, name: "Desk"}, opts(ctx))
    %{stand_in: stand_in, models: models, provider: provider, workflow: workflow}
  end

  defp provider!(ctx, stand_in, extra), do: AI.provider!(stand_in, extra ++ opts(ctx))

  defp step(type, settings),
    do: %{"id" => "ask", "group" => "g", "type" => type, "name" => "Ask", "settings" => settings}

  defp dumped(steps, parts \\ %{}) do
    {:ok, graph} =
      %{
        "meta" => %{"name" => "Desk"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => steps
      }
      |> Map.merge(parts)
      |> Document.to_graph()
      |> Graph.builder()

    Graph.dump(graph)
  end

  defp ctx_of(ctx), do: %{actor: ctx.admin, site_id: ctx.site.id, id: ctx.workflow.id}

  defp found(steps, ctx), do: steps |> dumped() |> StepAudit.findings(ctx_of(ctx))
  defp rules(steps, ctx), do: steps |> found(ctx) |> Enum.map(& &1.rule)

  defp agent(settings),
    do: step("ai.agent", Map.merge(%{"prompt" => "x", "max_cost" => 0.5}, settings))

  test "a comparison that goes on without a candidate or its judge says which has no model",
       ctx do
    compare = &[step("ai.compare", %{"prompt" => "{{input.x}}", "candidates" => &1})]
    both = compare.([%{"job" => "default"}, %{"job" => "writing"}])

    assert [%{rule: "ai_no_key", level: :warning, node: "ask", field: "model"} = finding] =
             found(both, ctx)

    assert unmarked(finding.detail) =~ "\"Writing\" has no model"

    provider!(ctx, ctx.stand_in, job: "writing", models: ["writing-model"], fallback: false)
    assert [%{rule: "ai_no_key", detail: detail}] = found(both, ctx)
    assert unmarked(detail) =~ "\"Judge\" has no model"

    # A step that would stop the run is the to-do item's (`MishkaAutomation.AI.Hooks.ToDo`).
    assert found([step("ai.generate", %{"prompt" => "x", "job" => "chat"})], ctx) == []
  end

  test "a judge on a compared model is said, and one apart is not", ctx do
    provider!(ctx, ctx.stand_in, job: "judge", models: ["judge-model"], fallback: false)
    provider!(ctx, ctx.stand_in, job: "writing", models: ["writing-model"], fallback: false)
    compare = &[step("ai.compare", %{"prompt" => "{{input.x}}", "candidates" => &1})]

    assert rules(compare.([%{"job" => "writing"}, %{"job" => "default"}]), ctx) == []

    judge =
      MishkaAutomation.ModelJob
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.find(&(&1.job == "judge"))

    assert [%{rule: "ai_judge", node: "ask", field: "candidates"}] =
             found(compare.([%{"job" => "writing"}, %{"model_id" => judge.model_id}]), ctx)
  end

  test "a step that reads, sorts or compares says when its prompt holds nothing from the run",
       ctx do
    provider!(ctx, ctx.stand_in, job: "writing", models: ["writing-model"], fallback: false)
    provider!(ctx, ctx.stand_in, job: "judge", models: ["judge-model"], fallback: false)

    settings = %{
      "ai.extract" => %{"fields" => [%{"name" => "city", "kind" => "text"}]},
      "ai.classify" => %{
        "labels" => [%{"key" => "a", "means" => "A"}, %{"key" => "b", "means" => "B"}]
      },
      "ai.compare" => %{"candidates" => [%{"job" => "writing"}, %{"job" => "default"}]}
    }

    for {type, own} <- settings do
      asked = &rules([step(type, Map.merge(own, &1))], ctx)
      bare = %{"prompt" => "Read the name and the city from the text."}

      assert [%{rule: "ai_not_given", level: :warning, node: "ask", field: "prompt"} = finding] =
               found([step(type, Map.merge(own, bare))], ctx)

      assert finding.message =~ "nothing from the run is in this prompt"
      assert finding.suggestion =~ "+ Value from a step"

      assert asked.(Map.put(bare, "instructions", "{{input.text}}")) == ["ai_not_given"]
      assert asked.(%{"prompt" => "Read {{text}}"}) == ["ai_not_given"]
      assert asked.(%{"prompt" => ""}) == []

      for path <- ~w(input.text steps.page.output.words trigger.body item.message) do
        assert asked.(%{"prompt" => "Read this: {{#{path}}}"}) == []
      end
    end

    assert rules([step("ai.generate", %{"prompt" => "Write a greeting."})], ctx) == []
    assert rules([agent(%{"prompt" => "Tidy the drafts"})], ctx) == []
  end

  test "an agent with no most cost says so", ctx do
    assert rules([agent(%{"max_cost" => nil})], ctx) == ["ai_no_cap"]
    assert rules([agent(%{})], ctx) == []
  end

  test "an agent that asks for more rounds than the site allows says both numbers", ctx do
    assert rules([agent(%{"rounds" => 12})], ctx) == []

    assert [%{rule: "ai_over_rounds", field: "rounds", detail: detail}] =
             found([agent(%{"rounds" => 13})], ctx)

    assert unmarked(detail) =~
             "Its Most rounds is 13, and the site stops every agent step after 12"

    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"agent_rounds" => 3})
    assert rules([agent(%{"rounds" => 4})], ctx) == ["ai_over_rounds"]
    assert rules([agent(%{"rounds" => 3})], ctx) == []
  end

  test "an agent whose model has no known price says what stops it, whatever its most cost",
       ctx do
    %{models: models} =
      provider!(ctx, ctx.stand_in, job: "writing", models: ["nobodys-model"], fallback: false)

    id = models["nobodys-model"].id

    for settings <- [
          %{"job" => "writing"},
          %{"job" => "writing", "max_cost" => nil},
          %{"model_id" => id}
        ] do
      assert [%{rule: "ai_no_price", level: :warning, node: "ask", field: "max_cost"} = finding] =
               found([agent(settings)], ctx)

      assert unmarked(finding.detail) =~ "No price is known for nobodys-model"
      assert finding.detail =~ "Most rounds and Most tool calls still stop it"
    end

    assert rules([step("ai.generate", %{"prompt" => "x", "model_id" => id})], ctx) == []

    models["nobodys-model"]
    |> Ash.Changeset.for_update(:update, %{price_in: 0, price_out: 0}, opts(ctx))
    |> Ash.update!()

    assert rules([agent(%{"model_id" => id})], ctx) == [], "a price of 0 is a price"
  end

  test "a tool that always asks, whose cards nobody named may answer, says so", ctx do
    tool = "automation:run:read"
    stranger = create_user!(site_id: create_site!().id, email: "away@elsewhere.test")

    asks = fn names ->
      rules([agent(%{"tools" => [tool], "ask_before" => [tool], "answered_by" => names})], ctx)
    end

    assert asks.(["user:" <> stranger.id]) == ["ai_nobody_answers"]

    buyer = create_user!(site_id: ctx.site.id)
    assert asks.(["user:" <> buyer.id]) == ["ai_nobody_answers"], "they cannot open Decisions"
    assert asks.(["role:editor"]) in [[], ["ai_nobody_answers"]]
    assert asks.(["user:" <> stranger.id, "user:" <> ctx.admin.id]) == []
    assert asks.(["user:not-an-id"]) == ["ai_nobody_answers"]
    assert asks.([]) == []
    assert asks.(["permission:admin:dashboard:automation:decision"]) == []

    alone = %{"tools" => [tool], "answered_by" => ["user:" <> stranger.id]}
    assert rules([agent(alone)], ctx) == [], "a read runs alone at level 2, so no card is opened"
  end

  test "the workflow's people, whom an agent that names nobody asks, are judged the same", ctx do
    tool = "automation:run:read"
    stranger = create_user!(site_id: create_site!().id, email: "away@elsewhere.test")

    asks = fn people, names ->
      [agent(%{"tools" => [tool], "ask_before" => [tool], "answered_by" => names})]
      |> dumped(%{"metadata" => %{"cards" => %{"answered_by" => people}}})
      |> StepAudit.findings(ctx_of(ctx))
      |> Enum.map(& &1.rule)
    end

    assert asks.([stranger.id], []) == ["ai_nobody_answers"]
    assert asks.([stranger.id, ctx.admin.id], []) == []
    assert asks.([stranger.id], ["user:" <> ctx.admin.id]) == []
  end

  test "an approval whose named people cannot open Decisions says so, its own or the workflow's",
       ctx do
    buyer = "user:" <> create_user!(site_id: ctx.site.id).id
    admin = "user:" <> ctx.admin.id

    judged = fn own, people ->
      for(
        {id, type} <- [{"go", "approval"}, {"why", "question"}],
        do: Map.put(step(type, %{"prompt" => "Go?", "answered_by" => own}), "id", id)
      )
      |> dumped(%{"metadata" => %{"cards" => %{"answered_by" => people}}})
      |> StepAudit.findings(ctx_of(ctx))
    end

    for {own, people} <- [{[buyer], []}, {[], [buyer]}, {[buyer], [admin]}] do
      assert {[%{node: "go"} = finding, %{node: "why"}], [_people]} =
               queries(fn -> judged.(own, people) end)

      assert {finding.rule, finding.level, finding.field, finding.message} ==
               {"nobody_can_answer", :warning, "answered_by", "Nobody it names can answer"}

      assert finding.detail =~ "so its cards wait for a full admin."
    end

    for names <- [[buyer, admin], [buyer, "role:publisher"], ["permission:blog:x"], []],
        {own, people} <- [{names, []}, {[], names}],
        do: assert(judged.(own, people) == [])

    tool = "automation:run:read"
    asks = agent(%{"tools" => [tool], "ask_before" => [tool], "answered_by" => [admin]})
    go = Map.put(step("approval", %{"prompt" => "Go?", "answered_by" => [buyer]}), "id", "go")
    assert {:ok, []} = Kept.never(ctx.site.id)
    assert Kept.of(ctx.site.id) == []
    {_none, alone} = queries(fn -> found([asks], ctx) end)
    {both, asked} = queries(fn -> found([asks, go], ctx) end)
    assert Enum.map(both, & &1.rule) == ["nobody_can_answer"]
    assert Enum.sort(asked) == Enum.sort(alone)
  end

  test "a tool the site never allows in a workflow is named, once a step", ctx do
    tools = ["automation:run:read", "runtime:page:read", "runtime:page:update"]

    never = fn ->
      [agent(%{"tools" => tools})] |> found(ctx) |> Enum.filter(&(&1.rule == "ai_never_allowed"))
    end

    assert never.() == []

    {:ok, rule} = MishkaAutomation.block_step("runtime:page:*", "A person does it.", opts(ctx))
    assert [%{node: "ask", detail: detail}] = never.()
    assert detail =~ "runtime:page:read"
    assert detail =~ "runtime:page:update"
    refute detail =~ "automation:run:read"

    :ok = Ash.destroy!(rule, opts(ctx))
    assert never.() == []
  end

  test "a tool that is off or set to Never on the site is named, once a step", ctx do
    tools = ["knowledge.search", "knowledge.save", "workflows.list"]

    stopped = fn ->
      [agent(%{"tools" => tools})] |> found(ctx) |> Enum.filter(&(&1.rule == "ai_tool_stopped"))
    end

    assert stopped.() == []

    {:ok, _set} =
      StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of("knowledge.save"), :never)

    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, Tools.of("knowledge.search"), false)

    assert [%{node: "ask", field: "tools", level: :warning, detail: detail}] = stopped.()
    assert unmarked(detail) =~ "without them: knowledge.search, knowledge.save."
  end

  test "a tool the workflow's owner may not use is named, whoever looks", ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    owner =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    MishkaAutomation.add_member!(
      %{project_id: ctx.project.id, user_id: owner.id, role: :editor},
      opts(ctx)
    )

    tools = ["workflows.list", "knowledge.search", "no_such:tool:read"]
    ask = [agent(%{"tools" => tools})]

    named = fn workflow, actor ->
      ask
      |> dumped()
      |> StepAudit.findings(%{actor: actor, site_id: ctx.site.id, id: workflow && workflow.id})
      |> Enum.filter(&(&1.rule == "ai_not_for_owner"))
    end

    theirs =
      create_workflow!(
        %{project_id: ctx.project.id, name: "Theirs"},
        actor: owner,
        tenant: ctx.site.id
      )

    master = create_user_with_permissions!(["*"], [])

    for viewer <- [ctx.admin, owner, master] do
      assert [%{node: "ask", field: "tools", detail: detail} = found] = named.(theirs, viewer)
      assert unmarked(found.message) == "The workflow's owner may not use one of its tools"
      assert unmarked(found.suggestion) =~ "Give the owner the right to use it, or take it off"
      assert detail =~ "knowledge.search"
      refute detail =~ "workflows.list"
      refute detail =~ "no_such:tool:read"
      assert detail =~ "may differ"
    end

    assert named.(ctx.workflow, owner) == []
    assert named.(nil, ctx.admin) == []

    two = [agent(%{"tools" => ["knowledge.search", "knowledge.save"]})]

    assert [%{message: message, suggestion: suggestion}] =
             two
             |> dumped()
             |> StepAudit.findings(%{actor: ctx.admin, site_id: ctx.site.id, id: theirs.id})
             |> Enum.filter(&(&1.rule == "ai_not_for_owner"))

    assert unmarked(message) == "The workflow's owner may not use 2 of its tools"
    assert unmarked(suggestion) =~ "Give the owner the right to use them, or take them off"
    assert [_not_saved] = named.(nil, owner)
  end

  test "whose rights an agent's tools are held to is one read, two when somebody else looks",
       ctx do
    steps =
      for n <- 1..3, do: Map.put(agent(%{"tools" => ["workflows.list"]}), "id", "ask#{n}")

    # The node keeps the site's rules; a test before this one may have left them to be read again.
    assert {:ok, []} = Kept.never(ctx.site.id)
    _rules_kept = found(steps, ctx)
    {_found, none} = queries(fn -> found([agent(%{})], ctx) end)
    {_found, own} = queries(fn -> found(steps, ctx) end)
    assert own -- none == ["mishka_automation_workflows"]

    master = create_user_with_permissions!(["*"], [])
    seen = %{ctx_of(ctx) | actor: master}
    {_found, other} = queries(fn -> StepAudit.findings(dumped(steps), seen) end)
    assert length(other -- own) in 1..2
  end

  describe "a start from outside" do
    @writes "runtime:page:update"
    @reads "runtime:page:read"
    @webhook %{"triggers" => [%{"type" => "webhook"}]}

    defp outside(settings, ctx, parts \\ @webhook, seen \\ %{}) do
      [agent(Map.merge(%{"tools" => [@reads, @writes]}, settings))]
      |> dumped(parts)
      |> StepAudit.findings(Map.merge(ctx_of(ctx), seen))
      |> Enum.filter(&(&1.rule == "ai_outside_changes"))
    end

    test "names the tools that would change something with nobody asked", ctx do
      assert [%{level: :warning, node: "ask", field: "tools", detail: detail}] = outside(%{}, ctx)
      assert unmarked(detail) =~ "nobody asked: #{@writes}."

      for type <- ["event", "signal"] do
        assert [_warned] = outside(%{}, ctx, %{"triggers" => [%{"type" => type}]})
      end
    end

    test "says nothing of a start by a person or the clock, of reads, or of tools that ask",
         ctx do
      for type <- ["manual", "schedule"] do
        assert outside(%{}, ctx, %{"triggers" => [%{"type" => type}]}) == []
      end

      assert outside(%{"tools" => [@reads]}, ctx) == []
      assert outside(%{"tools" => []}, ctx) == []
      assert outside(%{"ask_before" => [@writes]}, ctx) == []
    end

    test "follows the site's own choice in the Library", ctx do
      assert [_warned] = outside(%{}, ctx)

      {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(@writes), :ask)
      assert outside(%{}, ctx) == []
    end

    test "is said of the steps its line reaches only", ctx do
      parts = %{
        "triggers" => [%{"type" => "manual"}, %{"type" => "webhook", "group" => "hook"}],
        "groups" => [
          %{"key" => "g", "name" => "g"},
          %{"key" => "hook", "name" => "hook"},
          %{"key" => "inner", "name" => "inner", "parent" => "hook"}
        ]
      }

      assert outside(%{}, ctx, parts) == []
      pipe = %{"pipes" => [%{"from" => "hook", "to" => "g", "on" => "success"}]}
      assert [%{node: "ask"}] = outside(%{}, ctx, Map.merge(parts, pipe))

      inside = agent(%{"tools" => [@writes]}) |> Map.put("group", "inner")

      assert "ai_outside_changes" in ([inside]
                                      |> dumped(parts)
                                      |> StepAudit.findings(ctx_of(ctx))
                                      |> Enum.map(& &1.rule))
    end

    test "Ask before them puts them in the step's own list, and then nothing is left", ctx do
      document =
        dumped([agent(%{"tools" => [@reads, @writes], "ask_before" => [@reads]})], @webhook)

      [found] =
        document
        |> StepAudit.findings(ctx_of(ctx))
        |> Enum.filter(&(&1.rule == "ai_outside_changes"))

      assert [%{fix: "ask_before", run: {module, function}}] = found.fixes
      asked = %{targets: [{:node, "ask"}], document: document, ctx: ctx_of(ctx)}

      assert {:ops, [%{id: "ask", path: ["settings", "ask_before"], value: [@reads, @writes]}],
              label} = apply(module, function, [asked])

      assert unmarked(label) == "Fixed: a step asks before its tools change something"
      assert outside(%{"ask_before" => [@reads, @writes]}, ctx) == []
      assert {:error, _said} = apply(module, function, [%{asked | targets: [{:node, "gone"}]}])
    end
  end

  describe "words from outside given to an agent with tools" do
    @asks %{"prompt" => "Help with {{input.text}}", "tools" => ["runtime:page:read"]}

    defp told(steps, ctx, parts \\ %{"triggers" => [%{"type" => "webhook"}]}) do
      steps
      |> dumped(parts)
      |> StepAudit.findings(ctx_of(ctx))
      |> Enum.filter(&(&1.rule in ["ai_outside_words", "ai_outside_changes"]))
    end

    test "names the step and says what then holds, in place of the finding of its tools", ctx do
      writes = Map.put(@asks, "tools", ["runtime:page:read", "runtime:page:update"])

      assert [%{rule: "ai_outside_words", node: "ask", field: "tools", detail: detail}] =
               told([agent(writes)], ctx)

      assert unmarked(detail) =~ "A webhook"
      assert unmarked(detail) =~ "at every level"
      assert [%{rule: "ai_outside_words"}] = told([agent(@asks)], ctx)
    end

    test "is said of words a step before it fetched, and not of a typed answer", ctx do
      page =
        step("http", %{"url" => "https://example.com", "method" => "GET"})
        |> Map.put("id", "page")

      labels = [%{"key" => "bug", "means" => "A bug."}, %{"key" => "idea", "means" => "An idea."}]

      sort =
        step("ai.classify", %{"prompt" => "{{steps.page.output.body}}", "labels" => labels})
        |> Map.put("id", "sort")

      by_hand = %{"triggers" => [%{"type" => "manual"}]}
      reads = &agent(Map.put(@asks, "prompt", &1))

      assert [%{rule: "ai_outside_words"}] =
               told([page, reads.("{{steps.page.output.body}}")], ctx, by_hand)

      assert told([page, sort, reads.("A {{steps.sort.output.label}}")], ctx, by_hand) == []
      assert told([reads.("{{input.text}}")], ctx, by_hand) == []
      assert told([agent(Map.put(@asks, "tools", []))], ctx) == []
    end
  end

  describe "a start from outside and money" do
    defp unheld(steps, ctx, type, seen \\ %{}) do
      steps
      |> dumped(%{"triggers" => [%{"type" => type}]})
      |> StepAudit.findings(Map.merge(ctx_of(ctx), seen))
      |> Enum.filter(&(&1.rule == "ai_no_budget"))
    end

    test "says once that no budget holds it, until its own, its project's or the site's does",
         ctx do
      asks = [step("ai.generate", %{"prompt" => "x"}), Map.put(agent(%{}), "id", "then")]

      assert [%{level: :warning, node: "ask", message: message}] = unheld(asks, ctx, "webhook")
      assert message == "No budget holds what it spends"
      assert [_warned] = unheld(asks, ctx, "webhook", %{id: nil})

      other = create_project!(opts(ctx))
      theirs = create_workflow!(%{project_id: other.id, name: "Theirs"}, opts(ctx))
      beside = create_workflow!(%{project_id: ctx.project.id, name: "Beside"}, opts(ctx))
      warned = fn workflow -> unheld(asks, ctx, "webhook", %{id: workflow.id}) != [] end

      budget!(ctx.site, scope: :project, scope_id: other.id, cap: 10)
      assert Enum.map([theirs, ctx.workflow, beside], warned) == [false, true, true]

      budget!(ctx.site, scope: :workflow, scope_id: ctx.workflow.id, cap: 10)
      assert Enum.map([theirs, ctx.workflow, beside], warned) == [false, false, true]

      budget!(ctx.site, cap: 10)
      assert Enum.map([theirs, ctx.workflow, beside], warned) == [false, false, false]
      assert unheld(asks, ctx, "webhook", %{id: nil}) == []
    end

    test "says nothing of a start by a person or the clock, or with no AI step", ctx do
      asks = [step("ai.generate", %{"prompt" => "x"})]
      for type <- ["manual", "schedule"], do: assert(unheld(asks, ctx, type) == [])
      assert unheld([step("flow.log", %{"message" => "x"})], ctx, "webhook") == []
    end
  end

  test "reaches the editor through the registry, for a workflow only", ctx do
    document = dumped([agent(%{"max_cost" => nil})])

    given = fn editor ->
      Events.audit_checks([], %{editor: editor, document: document, ctx: ctx_of(ctx)})
    end

    assert Enum.any?(given.(WorkflowKind.key()), &(&1.rule == "ai_no_cap"))
    refute Enum.any?(given.("page"), &(&1.rule == "ai_no_cap"))
  end

  test "a draft with no AI step reads nothing, and more AI steps read no more", ctx do
    log = step("flow.log", %{"message" => "x"})
    assert {[], []} = queries(fn -> found([log], ctx) end)

    # What Safety said of the models it asks.
    assert {[], [_safety]} =
             queries(fn -> found([step("ai.generate", %{"prompt" => "x"})], ctx) end)

    one = [agent(%{})]
    three = for n <- 1..3, do: Map.put(hd(one), "id", "ask#{n}")
    {[], asked} = queries(fn -> found(one, ctx) end)
    assert length(asked) == 6
    assert {[], ^asked} = queries(fn -> found(three, ctx) end)
  end

  test "an agent a start from outside reaches reads the tools' rules once, however many", ctx do
    tools = %{"tools" => ["runtime:page:update"]}
    webhook = %{"triggers" => [%{"type" => "webhook"}]}
    three = for n <- 1..3, do: Map.put(agent(tools), "id", "ask#{n}")
    read = &queries(fn -> StepAudit.findings(dumped(&1, webhook), ctx_of(ctx)) end)
    assert {:ok, []} = Kept.never(ctx.site.id)
    assert Kept.of(ctx.site.id) == []

    {found, asked} = read.([agent(tools)])
    rules = ["ai_not_for_owner", "ai_outside_changes"]
    assert Enum.map(found, & &1.rule) == rules ++ ["ai_no_budget"]

    {found, ^asked} = read.(three)

    assert Enum.frequencies_by(found, & &1.rule) ==
             %{"ai_not_for_owner" => 3, "ai_outside_changes" => 3, "ai_no_budget" => 1}

    assert length(asked) == 9
  end
end
