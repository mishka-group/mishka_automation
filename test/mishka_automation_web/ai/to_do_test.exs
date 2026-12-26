# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.ToDoTest do
  @moduledoc """
  An AI step no model answers, said before the workflow is published (#269): the to-do item
  `models` (`MishkaAutomation.AI.Hooks.ToDo`) names the job or the provider that is missing with a
  link to Settings, holds a publish from the page and from the editor, and pins the Audit's
  `ai_no_key` on the step; what still answers holds nothing; and the queries it takes.
  """
  # The stand-in's provider kind is a plugin on a global event; serve_localhost!/1 caches the site.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.Publishing
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Test.AI
  alias MishkaAutomation.Workflow.ToDo
  alias MishkaAutomationWeb.Builder.Document

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    %{opts: opts}
  end

  defp step(id, settings, type \\ "ai.generate"),
    do: %{
      "id" => id,
      "group" => "g",
      "type" => type,
      "name" => id,
      "settings" => Map.put(settings, "prompt", "Write it.")
    }

  # Tried once, so its models are all that can hold it.
  defp workflow!(ctx, steps) do
    draft = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "Desk"}],
      "steps" => steps
    }

    workflow = create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
    start_run!(%{workflow_id: workflow.id, sandbox: true}, ctx.opts)
    workflow
  end

  defp provider!(ctx, more \\ []), do: AI.provider!(AI.stand_in!(), more ++ ctx.opts)

  defp job!(ctx, job, models, fallback \\ nil) do
    [
      job: job,
      model_id: models["stand-in-small"].id,
      fallback_id: fallback && models[fallback].id
    ]
    |> Kernel.++(ctx.opts)
    |> Generator.model_job()
    |> Generator.generate()
  end

  # The publish window names what is open and stops nothing, a line each with its way, under "Publish".
  defp assert_advised(ctx, workflow) do
    path = "/admin/dashboard/automation/workflows/#{workflow.id}"
    {:ok, view, _html} = live(ctx.conn, path)
    view |> element("[data-testid=workflow-publish]") |> render_click()
    assert has_element?(view, "[data-testid=publish-go]")

    for {key, label, to} <- [
          {"evals", "eval case", "/automation/evals/"},
          {"checks", "Every AI step has a check", "chip=checks"},
          {"budget", "Give it a monthly budget", "tab=trust"}
        ] do
      line = "[data-testid=publish-advice-#{key}]"
      assert has_element?(view, line, label)
      assert has_element?(view, "#{line} a[href*='#{to}']")
    end

    assert has_element?(view, "#workflow-publish-drawer [data-role=gervaz-panel-tile] svg path")
  end

  defp item(ctx, workflow),
    do:
      workflow
      |> Ash.load!([:to_do], ctx.opts)
      |> Map.get(:to_do)
      |> Enum.find(&(&1.key == "models"))

  defp why(ctx, workflow), do: ctx |> item(workflow) |> Map.get(:detail) |> unmarked()

  # The editor's findings of the workflow's draft that hold its publish.
  defp holding(ctx, workflow) do
    {:ok, graph} = workflow.draft |> Document.to_graph() |> MishkaCmsBuilder.Graph.builder()

    graph
    |> MishkaCmsBuilder.Graph.dump()
    |> Document.problems(%{actor: ctx.admin, site_id: ctx.site.id, id: workflow.id})
    |> Enum.filter(&Publishing.holds?/1)
  end

  test "a job with no model holds the publish, on the page and in the editor, until it has one",
       ctx do
    %{models: models} = provider!(ctx)
    steps = [step("facts", %{"job" => "fast_cheap"}), step("write", %{"job" => "default"})]
    workflow = workflow!(ctx, steps)

    assert why(ctx, workflow) == ~s(The job "Fast and cheap" has no model on this site.)

    assert [%{rule: "ai_no_key", level: :warning, node: "facts", field: "model"} = found] =
             holding(ctx, workflow)

    assert unmarked(found.detail) == ~s(The job "Fast and cheap" has no model on this site.)

    editor = %{id: workflow.id, actor: ctx.admin}
    assert {:error, said} = Publishing.publish(%{}, %{"note" => nil}, editor)
    assert unmarked(said) == "Fix 1 thing first: Its AI steps have a model."
    assert {:error, _held} = MishkaAutomation.go_live(workflow, %{}, ctx.opts)

    {:ok, view, _html} =
      live(ctx.conn, "/admin/dashboard/automation/workflows/#{workflow.id}")

    assert has_element?(
             view,
             "[data-testid=workflow-to-do-models][data-done=false]",
             words(~s(The job "Fast and cheap" has no model on this site.))
           )

    assert has_element?(
             view,
             ~s([data-testid=workflow-to-do-models-action][href$="/automation/settings?section=models"]),
             "Open Settings"
           )

    view |> element("[data-testid=workflow-publish]") |> render_click()
    assert has_element?(view, "[data-testid=publish-item-models]", "Still open")
    refute has_element?(view, "[data-testid=publish-go]")

    job!(ctx, "fast_cheap", models)
    assert %{done: true, detail: detail} = item(ctx, workflow)
    assert detail in [nil, ""]
    assert holding(ctx, workflow) == []
    assert_advised(ctx, workflow)
    assert {:ok, %{said: _live}} = Publishing.publish(%{}, %{"note" => nil}, editor)
  end

  test "a master reads the same of a site's draft", ctx do
    workflow = workflow!(ctx, [step("write", %{"job" => "writing"})])
    master = create_user_with_permissions!(["*"], site_id: nil)
    read = Ash.get!(MishkaAutomation.Workflow, workflow.id, action: :read_any, actor: master)

    assert %{done: false, detail: detail} =
             read
             |> Ash.load!([:to_do], actor: master, tenant: ctx.site.id)
             |> Map.get(:to_do)
             |> Enum.find(&(&1.key == "models"))

    assert unmarked(detail) == ~s(The job "Writing" has no model on this site.)
  end

  test "a provider with no key, a model that is off or gone, and a fallback that answers", ctx do
    %{models: models, provider: provider} = provider!(ctx, keys: [])
    small = models["stand-in-small"]
    named = workflow!(ctx, [step("write", %{"model_id" => small.id})])
    assert why(ctx, named) =~ "#{provider.name} has no key."

    gone = workflow!(ctx, [step("write", %{"model_id" => Ash.UUID.generate()})])
    assert why(ctx, gone) == "The model it names is not on this site any more."

    %{models: models} = provider!(ctx, job: "writing")
    by_job = workflow!(ctx, [step("write", %{"job" => "writing"})])
    assert item(ctx, by_job).done

    off = &(&1 |> Ash.Changeset.for_update(:update, %{off: true}, ctx.opts) |> Ash.update!())

    off.(models["stand-in-small"])
    assert item(ctx, by_job).done, "its fallback answers"
    off.(models["stand-in-large"])
    assert why(ctx, by_job) == "The model stand-in-small is off."
  end

  test "a comparison goes on without one of its models, and stops when none answers", ctx do
    provider!(ctx)
    compare = &[step("pick", %{"candidates" => &1}, "ai.compare")]

    some = workflow!(ctx, compare.([%{"job" => "default"}, %{"job" => "writing"}]))
    assert item(ctx, some).done
    assert holding(ctx, some) == []

    none = workflow!(ctx, compare.([%{"job" => "fast_cheap"}, %{"job" => "writing"}]))
    assert why(ctx, none) =~ "has no model on this site."
    assert [%{rule: "ai_no_key", node: "pick"}] = holding(ctx, none)
  end

  test "it takes five queries for every AI step at once, two when no job is set, none without one",
       ctx do
    provider!(ctx)

    asked = fn steps ->
      facts = %{site_id: ctx.site.id, draft_problems: [], tried_in_sandbox: true}
      {items, tables} = queries(fn -> ToDo.items(Map.put(facts, :draft, %{"steps" => steps})) end)
      {Enum.any?(items, &(&1.key == "models")), length(tables)}
    end

    assert asked.([step("a", %{}), step("b", %{"job" => "writing"}), step("c", %{})]) == {true, 5}
    assert asked.([step("a", %{"job" => "writing"})]) == {true, 2}

    assert asked.([%{"id" => "say", "type" => "flow.log", "settings" => %{"message" => "Hi"}}]) ==
             {false, 0}
  end
end
