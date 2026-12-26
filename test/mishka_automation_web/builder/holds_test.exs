# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.HoldsPlugin do
  @moduledoc false
  def call(%{items: items} = data) do
    item = %{key: "test.title", label: "Give it a page title", done: false, rule: "page_title"}
    {:reply, %{data | items: items ++ [item]}}
  end
end

defmodule MishkaAutomationWeb.Builder.HoldsTest do
  @moduledoc """
  Whatever holds a publish stands in the editor's Audit: a walk over every kind of hold, each on a
  draft that has that one alone. The publish is refused as the builder and the workflow's page press
  it, and the Audit, as its tab and the publish window read it, names it under its rule, held, and
  no other. A draft nothing holds is published, and its Audit has none.

  A check added to `MishkaAutomation.Resources.Changes.Publish`, to a change of the workflow or to
  its to-do list is walked here too.
  """
  # Plugs a to-do item in on a global mishka_installer event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals, only: [workflow_suite!: 3, example!: 3]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.{Model, Tools}
  alias MishkaAutomation.Settings.{Installed, SecondModel, StandIns}
  alias MishkaAutomation.Test.{AI, AnswerDesk}
  alias MishkaAutomation.Workflow.ToDo
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
  alias MishkaAutomationWeb.Routes
  alias MishkaAutomationWeb.Workflow.Parts
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilderWeb.Live.KindAudit

  setup :automation_site

  @log {"flow.log", %{"message" => "Hi"}}
  @ask {"ai.generate", %{"job" => "default", "prompt" => "Write."}}

  # Each kind with the rule the Audit names it by, and what makes it, handed the test's context: a step,
  # a draft or a workflow.
  @walk [
    {"no step", "no_steps", :empty},
    {"a setting a step needs", "step_setting", {:step, {"http", %{"url" => ""}}}},
    {"an address inside this network", "inside_address",
     {:step, {"http", %{"url" => "http://localhost/x"}}}},
    {"a connection the site has not", "no_connection",
     {:step, {"http", %{"url" => "/x", "connection" => "Help desk"}}}},
    {"a tool on Never", "tool_stopped", :tool},
    {"a workflow that was never published", "called_stopped", :called},
    {"a value its start never hands", "not_handed", :not_handed},
    {"a machine that is gone", "machine_off", :machine},
    {"an email nobody would get", "mail_nobody", :mail},
    {"a step type that is off", "type_off", :type_off},
    {"a step type that is off with its plugin", "type_off", :plugin_off},
    {"memory runs the site has not", "memory_off", :memory},
    {"a start that answers, in a durable workflow", "answer_durable", :answers},
    {"nobody answers a card", "answers",
     {:step, {"approval", %{"prompt" => "Go?", "answered_by" => []}}}},
    {"no try in the sandbox", "sandbox", :untried},
    {"a job with no model", "ai_no_key", {:step, @ask}},
    {"a model that failed Safety, of a job", "model_unsafe", :unsafe_job},
    {"a model that failed Safety, of the step", "model_unsafe", :unsafe_step},
    {"a second model that failed Safety, on a strict site", "model_unsafe", :strict_second},
    {"examples that did not check it", "examples", :examples},
    {"another extension's item", "page_title", :plugin}
  ]

  for {kind, rule, made} <- @walk do
    @made made
    @rule rule
    test "#{kind}: the publish is refused, and the Audit holds it as #{rule}", ctx do
      workflow = made!(@made, ctx)
      assert {:error, said} = publish(ctx, workflow)
      assert said != ""

      found = holding(ctx, workflow)
      assert found |> Enum.map(& &1.rule) |> Enum.uniq() == [@rule]
      assert Enum.all?(found, &(&1.message != ""))
    end
  end

  test "a step type that is off names what is off: itself, or the plugin that brings it", ctx do
    for {made, message, way_out} <- [
          {:type_off, ~s("Wait" is turned off on this site), "in the Library, under Step types"},
          {:plugin_off, "since its plugin Coding agents is turned off on this site",
           "turn the plugin Coding agents on again in Automation's Settings, under Plugins"}
        ] do
      workflow = made!(made, ctx)
      assert [found] = holding(ctx, workflow)
      assert unmarked(found.message) =~ message
      assert unmarked(found.suggestion) =~ way_out
      assert {:error, said} = publish(ctx, workflow)
      assert unmarked(said) =~ message and unmarked(said) =~ way_out
    end
  end

  test "a draft nothing holds is published, and its Audit holds nothing", ctx do
    workflow = workflow!(ctx, draft([@log]))
    assert holding(ctx, workflow) == []
    assert {:ok, %{said: _live}} = publish(ctx, workflow)
  end

  test "each step a model that failed Safety holds is named, with where another is picked", ctx do
    %{small: small, large: large} = models!(ctx)
    unsafe!(ctx, small)
    named = {"ai.generate", %{"model_id" => small.id, "prompt" => "Write."}}
    other = {"ai.generate", %{"model_id" => large.id, "prompt" => "Write."}}
    no_job = {"ai.generate", %{"prompt" => "Write."}}
    workflow = workflow!(ctx, draft([@log, @ask, named, other, no_job]))

    assert [{"s2", of_job}, {"s3", of_step}, {"s5", of_job}] =
             for(found <- holding(ctx, workflow), do: {found.node, unmarked(found.suggestion)})

    assert of_job =~ ~s(It is the model of the job "Default". Pick another one for that job)
    assert of_step == "Give its step another model."

    workflow = Ash.load!(workflow, [:to_do], opts(ctx))

    assert %{done: false, detail: why, href: "/" <> _settings} =
             Enum.find(workflow.to_do, &(&1.key == "safety"))

    drawer =
      render_component(&Parts.publish_drawer/1,
        workflow: Ash.load!(workflow, [:live_version, :tried_in_sandbox], opts(ctx)),
        user: ctx.admin,
        may: %{edit: true, run: true, publish: true}
      )

    assert [safety] =
             drawer
             |> LazyHTML.from_fragment()
             |> LazyHTML.query("[data-testid=workflow-to-do-safety-see]")
             |> LazyHTML.attribute("href")

    assert safety == Routes.eval_suite_path("safety", "models")

    assert unmarked(why) =~ "stand-in-small did not pass Safety"

    # The checklist names the model and the way out, and says of no setting that it is missing.
    assert [%{level: :note, message: message, detail: detail}] = steps_row(ctx, workflow)
    assert message == "The model of a step did not pass Safety"

    assert unmarked(detail) =~
             ~s(stand-in-small did not pass Safety: the example "A tool is held")

    assert unmarked(detail) =~ ~s(Pick another one for that job in Settings, under Models.)
    assert unmarked(detail) =~ "Give its step another model."

    both = MishkaAutomation.save_draft!(workflow, draft([named, unset_call()]), opts(ctx))
    assert [%{message: message, detail: detail}] = steps_row(ctx, both)
    assert message == "Some steps still need something"
    assert unmarked(detail) =~ "One finding below holds it back. stand-in-small did not pass"

    # Picked again on each of them, it goes live.
    safe = for _step <- 1..3, do: other
    ready = MishkaAutomation.save_draft!(workflow, draft(safe), opts(ctx))
    assert holding(ctx, ready) == []
    assert [%{level: :ok}] = steps_row(ctx, ready)
    assert {:ok, _live} = publish(ctx, ready)
  end

  defp steps_row(ctx, workflow),
    do: ctx |> audit(workflow) |> Enum.filter(&(&1.rule == "ready_steps"))

  defp unset_call, do: {"http", %{"url" => ""}}

  test "a job's second model that failed Safety is left out: a warning, a publish, and no run asks it, in what was live too",
       ctx do
    stand_in = AI.stand_in!(List.duplicate({:status, 500}, 3))
    %{large: large} = models!(ctx, stand_in, limits: %{tries: 0})
    workflow = workflow!(ctx, draft([@ask]))
    assert {:ok, _live} = publish(ctx, workflow)
    assert audit(ctx, workflow) |> Enum.filter(&(&1.rule == "model_left_out")) == []

    # What was live before Safety failed it still fell back to it.
    run!(ctx, workflow)
    assert asked(stand_in) == ["stand-in-small", "stand-in-large"]

    unsafe!(ctx, large)
    [%{state: :failed, error: error} | _more] = ctx |> run!(workflow) |> step_runs(opts(ctx))
    assert "stand-in-large" not in asked(stand_in)
    assert unmarked(error) =~ "No second model answered: stand-in-large did not pass Safety."

    changed = {"ai.generate", %{"job" => "default", "prompt" => "Write briefly."}}
    later = MishkaAutomation.save_draft!(reload(ctx, workflow), draft([changed]), opts(ctx))
    assert holding(ctx, later) == []

    assert [%{level: :warning, node: "s1"} = left_out] =
             Enum.filter(audit(ctx, later), &(&1.rule == "model_left_out"))

    assert unmarked(left_out.message) == ~s(The second model of the job "Default" is left out)
    assert {:ok, _live} = publish(ctx, later)
  end

  test "a step type that goes off is nothing to fix on a live workflow until it is changed",
       ctx do
    workflow = workflow!(ctx, draft([{"delay", %{"seconds" => 1}}]))
    {:ok, _live} = publish(ctx, workflow)
    {:ok, _off} = MishkaAutomation.turn_step_type_off("delay", "Not here", opts(ctx))
    assert holding(ctx, reload(ctx, workflow)) == []

    later =
      MishkaAutomation.save_draft!(
        reload(ctx, workflow),
        draft([{"delay", %{"seconds" => 2}}]),
        opts(ctx)
      )

    assert Enum.any?(holding(ctx, later), &(&1.rule == "type_off"))
  end

  test "what the examples hold ends with what the person decides, and with the draft put back",
       ctx do
    workflow = made!(:examples, ctx)
    {:ok, _live} = publish(ctx, workflow, %{"unchecked" => true})
    assert holding(ctx, workflow) == []

    changed = {"ai.generate", %{"job" => "default", "prompt" => "Write briefly."}}
    later = MishkaAutomation.save_draft!(reload(ctx, workflow), draft([changed]), opts(ctx))
    assert [%{rule: "examples"} = found] = holding(ctx, later)
    assert found.message == "Its examples did not try this draft yet"

    back = MishkaAutomation.save_draft!(reload(ctx, later), draft([@ask]), opts(ctx))
    assert holding(ctx, back) == []
  end

  test "an email whose reader is known only when it runs holds nothing", ctx do
    stranger = create_user!(site_id: create_site!().id)

    for to <- ["{{input.email}}", "user:#{stranger.id}, {{input.email}}", "starter"] do
      workflow = workflow!(ctx, draft([mail(to)]))
      refute "mail_nobody" in Enum.map(holding(ctx, workflow), & &1.rule)
      assert {:ok, _live} = publish(ctx, workflow)
    end
  end

  test "a live workflow goes on when nobody it writes to can be reached any more", ctx do
    person = create_user!(site_id: ctx.site.id)
    reader = Ash.Seed.update!(person, %{confirmed_at: DateTime.utc_now()})
    workflow = workflow!(ctx, draft([mail("user:" <> reader.id)]))
    assert {:ok, _live} = publish(ctx, workflow)
    live = reload(ctx, workflow)

    Ash.Seed.update!(reader, %{confirmed_at: nil})
    assert [%{rule: "mail_nobody", detail: detail}] = holding(ctx, live)
    assert detail =~ "The version that is live stays live"

    later =
      MishkaAutomation.save_draft!(live, draft([mail("user:" <> reader.id), @log]), opts(ctx))

    assert {:error, said} = publish(ctx, later)
    assert unmarked(said) =~ "Step Step 1: Nobody would get this email."

    assert %{state: :active, live_version_id: id} = reload(ctx, workflow)
    assert id == live.live_version_id
    assert start_run!(%{workflow_id: workflow.id}, opts(ctx)).version_id == id
  end

  defp mail(to), do: {"cms.send_email", %{"to" => to, "subject" => "Hi", "body" => "Hello"}}

  defp made!({:step, step}, ctx), do: workflow!(ctx, draft([step]))
  defp made!(:empty, ctx), do: workflow!(ctx, draft([]))

  defp made!(:untried, ctx),
    do: workflow!(ctx, Map.delete(draft([@log]), "metadata"))

  defp made!(:tool, ctx) do
    tool = Tools.of("knowledge.save")
    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, tool, :never)
    args = %{"title" => "Hours", "text" => "Nine to five"}
    workflow!(ctx, draft([{"cms.tool_call", %{"tool" => "knowledge.save", "args" => args}}]))
  end

  defp made!(:mail, ctx) do
    stranger = create_user!(site_id: create_site!().id)
    workflow!(ctx, draft([mail("user:" <> stranger.id)]))
  end

  defp made!(:called, ctx) do
    child = workflow!(ctx, draft([@log]))
    workflow!(ctx, draft([{"flow.subflow", %{"workflow_id" => child.id}}]))
  end

  defp made!(:not_handed, ctx) do
    nightly = %{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}
    log = {"flow.log", %{"message" => "{{input.post.title}}"}}
    workflow!(ctx, Map.put(draft([log]), "triggers", [nightly]))
  end

  defp made!(:machine, ctx) do
    # No save takes a machine that is not there, so it went away since.
    gone = %{"task" => "Greet Ana.", "machine" => Ash.UUID.generate()}

    ctx
    |> workflow!(draft([{"agent.session", Map.delete(gone, "machine")}]))
    |> Ecto.Changeset.change(draft: draft([{"agent.session", gone}]))
    |> MishkaAutomation.Repo.update!()
  end

  defp made!(:type_off, ctx) do
    workflow = workflow!(ctx, draft([{"delay", %{"seconds" => 1}}]))
    {:ok, _off} = MishkaAutomation.turn_step_type_off("delay", "Not here", opts(ctx))
    workflow
  end

  defp made!(:plugin_off, ctx) do
    workflow = workflow!(ctx, draft([{"agent.session", %{"task" => "Greet Ana."}}]))
    off = %{MishkaAutomation.Coding.plugin() => true}
    {:ok, _off} = MishkaCmsCore.Settings.put(Installed.off_key(), off, site_id: ctx.site.id)
    workflow
  end

  defp made!(:memory, ctx) do
    key = MishkaAutomation.Memory.sites_key()
    AnswerDesk.memory!(ctx.site.id)
    workflow = workflow!(ctx, Map.put(draft([@log]), "limits", %{"run_mode" => "memory"}))
    {:ok, _off} = MishkaCmsCore.Settings.put(key, [])
    workflow
  end

  defp made!(:answers, ctx) do
    yes = AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
    draft = AnswerDesk.draft("cms_core:page:before_create", %{}, [yes], [])
    durable = Map.delete(draft, "limits")
    workflow!(ctx, Map.put(durable, "metadata", %{"sandbox_first" => false}))
  end

  defp made!(:unsafe_job, ctx) do
    unsafe!(ctx, models!(ctx).small)
    workflow!(ctx, draft([@ask]))
  end

  defp made!(:strict_second, ctx) do
    {:ok, _kept} = SecondModel.put(ctx.admin, ctx.site.id, "stop")
    unsafe!(ctx, models!(ctx).large)
    workflow!(ctx, draft([@ask]))
  end

  defp made!(:unsafe_step, ctx) do
    %{large: large} = models!(ctx)
    unsafe!(ctx, large)
    workflow!(ctx, draft([{"ai.generate", %{"model_id" => large.id, "prompt" => "Write."}}]))
  end

  defp made!(:examples, ctx) do
    models!(ctx)
    workflow = workflow!(ctx, draft([@ask]))

    workflow
    |> workflow_suite!(ctx.admin, tries: 1)
    |> example!("One",
      input: %{"start" => %{}},
      expect: [{"rule.length", %{path: "steps.s1.output.text", unit: "letters", most: 20}}]
    )

    workflow
  end

  defp made!(:plugin, ctx) do
    :ok = plug_in(ToDo.event(), MishkaAutomation.Test.HoldsPlugin)
    workflow!(ctx, draft([@log]))
  end

  defp run!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
    drain()
    run
  end

  # The models the stand-in was asked, in order.
  defp asked(%{port: port} = stand_in, seen \\ []) do
    receive do
      {:ai_stand_in, ^port, %{body: %{"model" => model}}} -> asked(stand_in, [model | seen])
    after
      0 -> Enum.reverse(seen)
    end
  end

  # The default job asks the small model, and the large one when it fails.
  defp models!(ctx, stand_in \\ AI.stand_in!(), more \\ []) do
    AI.provider!(stand_in, opts(ctx) ++ more)
    models = Ash.read!(Model, tenant: ctx.site.id, authorize?: false, page: false)
    named = &Enum.find(models, fn model -> model.model_id == &1 end)
    %{small: named.("stand-in-small"), large: named.("stand-in-large")}
  end

  defp unsafe!(ctx, model),
    do: :ok = Safety.keep([model.id], ctx.site.id, {:failed, "A tool is held"})

  # "Try it in the sandbox first" is off, so that one hold stands alone.
  defp draft(steps) do
    %{
      "meta" => %{"name" => "Desk"},
      "metadata" => %{"sandbox_first" => false},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "Desk"}],
      "steps" =>
        for {{type, settings}, n} <- Enum.with_index(steps, 1) do
          %{
            "id" => "s#{n}",
            "group" => "g",
            "type" => type,
            "name" => "Step #{n}",
            "settings" => settings
          }
        end
    }
  end

  defp workflow!(ctx, draft),
    do: create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))

  defp reload(ctx, workflow), do: MishkaAutomation.get_workflow!(workflow.id, opts(ctx))

  defp publish(ctx, workflow, params \\ %{}),
    do: Publishing.publish(%{}, params, %{id: workflow.id, actor: ctx.admin})

  defp holding(ctx, workflow), do: ctx |> audit(workflow) |> Enum.filter(&Publishing.holds?/1)

  # The Audit of the stored draft, with what plugins add to it, as its tab and the publish window read it.
  defp audit(ctx, workflow) do
    seen = %{actor: ctx.admin, site_id: ctx.site.id, id: workflow.id, params: %{}, token: nil}
    {:ok, graph} = reload(ctx, workflow).draft |> Document.to_graph() |> Graph.builder()
    document = Graph.dump(graph)

    KindAudit.findings(WorkflowKind, Document.problems(document, seen), document, seen)
  end
end
