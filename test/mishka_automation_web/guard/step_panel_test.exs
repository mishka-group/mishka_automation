# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Guard.StepPanelTest do
  @moduledoc "What the Guard tab of a step says of the words from outside it will read (`MishkaAutomationWeb.Builder.Guard`)."
  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Trigger
  alias MishkaAutomationWeb.Builder.{Audit, Document, Guard}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{DocumentSession, Graph}
  alias MishkaCmsBuilder.States.EditorSessionState

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{admin: admin, project: project}
  end

  defp step(id, type, settings),
    do: %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}

  defp post(text),
    do:
      step("last", "http", %{
        "url" => "https://chat.example/new",
        "method" => "POST",
        "body" => text
      })

  defp draft(steps, trigger \\ %{"type" => "webhook", "settings" => %{"verify" => "hmac_sha256"}}) do
    %{
      "meta" => %{"name" => "Notes"},
      "triggers" => [trigger],
      "groups" => for(%{"id" => id} <- steps, do: %{"key" => id, "name" => id}),
      "steps" => steps,
      "pipes" =>
        for(
          [%{"id" => from}, %{"id" => to}] <- Enum.chunk_every(steps, 2, 1, :discard),
          do: %{"from" => from, "to" => to}
        )
    }
  end

  # The level's way and the sentences the box of the step "last" says.
  defp said(ctx, draft, prepare \\ & &1) do
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    prepare.(workflow)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "last"))
    view |> element("#step-chip-guard") |> render_click()
    box = view |> element("[data-testid=step-guard-box]") |> render() |> unmarked()
    [_all, way] = Regex.run(~r/data-way="(\w+)"/, box)
    {way, box}
  end

  test "a step that sends such words on asks, and says what would let it run alone", ctx do
    {way, box} = said(ctx, draft([post("{{input.note}}")]))
    assert way == "asks"
    assert box =~ "This step asks first, at every level. It uses words somebody outside the site"
    assert box =~ "To let it run alone: use a sorted answer"
  end

  test "one that reads only a sorted answer, or no such words, runs by the level", ctx do
    sort =
      step("sort", "ai.classify", %{
        "prompt" => "{{input.note}}",
        "labels" => [
          %{"key" => "bug", "means" => "Broken"},
          %{"key" => "question", "means" => "Asks"}
        ]
      })

    for steps <- [[sort, post("{{steps.sort.output.label}}")], [post("Ready")]] do
      {way, box} = said(ctx, draft(steps))
      assert way == "alone"
      refute box =~ "outside the site may have written"
    end
  end

  test "an email to people of this site runs by the level, and says so", ctx do
    mate =
      Ash.Seed.update!(create_user!(site_id: ctx.site.id), %{confirmed_at: DateTime.utc_now()})

    mail =
      step("last", "cms.send_email", %{
        "to" => "user:#{mate.id}",
        "subject" => "News",
        "body" => "{{input.note}}"
      })

    {_way, box} = said(ctx, draft([mail]))
    assert box =~ "sends them only to people of this site, so the level decides"
  end

  test "an address such words choose is looked at first", ctx do
    {way, box} = said(ctx, draft([step("last", "http", %{"url" => "{{input.note}}"})]))
    assert way == "asks"
    assert box =~ "Words from outside decide where this call goes"
  end

  test "the Audit names in one line the steps such words make ask, and none for their sorted answer",
       ctx do
    found = fn steps ->
      {:ok, graph} = steps |> draft() |> Document.to_graph() |> Graph.builder()

      graph
      |> Graph.dump()
      |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
      |> Enum.filter(&(&1[:rule] == "outside_words"))
    end

    read = step("read", "http", %{"url" => "https://news.example/a"})
    assert [%{level: :note, node: "last"}] = found.([read, post("{{steps.read.output.body}}")])
    assert found.([read, post("Ready")]) == []
  end

  test "words of a source the site trusts leave the level as it is, and name the source", ctx do
    {way, box} =
      said(ctx, draft([post("{{input.note}}")]), fn workflow ->
        {:ok, _trusted} =
          Trigger
          |> Ash.read!(opts(ctx))
          |> Enum.find(&(&1.workflow_id == workflow.id))
          |> Scope.update(:trust, ctx.admin)
      end)

    assert way == "alone"
    assert box =~ "They count as the site"
  end

  test "a draft no source of which can be trusted costs no query", ctx do
    draft = draft([post("{{input.note}}")], %{"type" => "manual"})
    assert {%{}, []} = queries(fn -> Guard.outside(draft, ctx.site.id, Ecto.UUID.generate()) end)
  end
end
