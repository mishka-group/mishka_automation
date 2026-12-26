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

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.{Model, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.{AI, AnswerDesk}
  alias MishkaAutomation.Workflow.ToDo
  alias MishkaAutomationWeb.Builder.{Document, WorkflowKind}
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
    {"a machine that is gone", "machine_off", :machine},
    {"an email nobody would get", "mail_nobody", :mail},
    {"a step type that is off", "type_off", :type_off},
    {"memory runs the site has not", "memory_off", :memory},
    {"a start that answers, in a durable workflow", "answer_durable", :answers},
    {"nobody answers a card", "answers",
     {:step, {"approval", %{"prompt" => "Go?", "answered_by" => []}}}},
    {"no try in the sandbox", "sandbox", :untried},
    {"a job with no model", "ai_no_key", {:step, @ask}},
    {"a model that failed Safety, of a job", "model_unsafe", :unsafe_job},
    {"a model that failed Safety, of the step", "model_unsafe", :unsafe_step},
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

    assert %{done: false, detail: why, href: "/" <> _settings} =
             workflow
             |> Ash.load!([:to_do], opts(ctx))
             |> Map.fetch!(:to_do)
             |> Enum.find(&(&1.key == "safety"))

    assert unmarked(why) =~ "stand-in-small did not pass Safety"

    # Picked again on each of them, it goes live.
    safe = for _step <- 1..3, do: other
    ready = MishkaAutomation.save_draft!(workflow, draft(safe), opts(ctx))
    assert holding(ctx, ready) == []
    assert {:ok, _live} = publish(ctx, ready)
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

  # The default job asks the small model, and the large one when it fails.
  defp models!(ctx) do
    AI.provider!(AI.stand_in!(), opts(ctx))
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

  # The Audit of the stored draft, with what plugins add to it, as its tab and the publish window read it.
  defp holding(ctx, workflow) do
    seen = %{actor: ctx.admin, site_id: ctx.site.id, id: workflow.id, params: %{}, token: nil}
    {:ok, graph} = reload(ctx, workflow).draft |> Document.to_graph() |> Graph.builder()
    document = Graph.dump(graph)

    WorkflowKind
    |> KindAudit.findings(Document.problems(document, seen), document, seen)
    |> Enum.filter(&Publishing.holds?/1)
  end
end
