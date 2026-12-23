# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.CasesFileTest do
  @moduledoc """
  A suite's cases as a file (#330): what is exported comes back the same in another suite, with
  private details written over; a case of the same name stays or is replaced; and one refused case
  keeps the whole file out.
  """
  use MishkaAutomation.Test.Case, async: true

  import MishkaAutomation.Test.{Evals, Factory}

  alias MishkaAutomation.Evals.CasesFile

  setup :automation_site

  setup ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    ctx = %{ctx | admin: admin}

    workflow =
      &create_workflow!(%{project_id: ctx.project.id, name: &1, draft: draft()}, opts(ctx))

    from = workflow_suite!(workflow.("From"), admin)
    to = workflow_suite!(workflow.("To"), admin)
    Map.merge(ctx, %{from: from, to: to})
  end

  defp draft do
    %{
      "meta" => %{"name" => "Titles"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "main",
          "type" => "ai.generate",
          "name" => "Write",
          "settings" => %{"job" => "default", "prompt" => "A title about {{input.about}}"}
        }
      ]
    }
  end

  defp kase!(suite, name, about) do
    example!(suite, name,
      input: %{"start" => %{"about" => about}},
      expect: [{"rule.holds", %{path: "steps.write.output.text", texts: ["mug"]}, must: true}]
    )
  end

  defp body(suite) do
    {:ok, %{body: body, filename: name, content_type: "application/json"}} = CasesFile.file(suite)
    assert String.ends_with?(name, ".json")
    body
  end

  defp read(suite),
    do: suite |> examples() |> Enum.map(&Map.take(&1, [:name, :input, :expect, :held]))

  test "the cases of one suite come back in another", ctx do
    kase!(ctx.from, "Mugs", "the blue mug")
    kase!(ctx.from, "Plates", "a plate")

    assert {:ok, %{added: 2, replaced: 0, left: 0}} =
             CasesFile.import(body(ctx.from), ctx.to, ctx.admin, false)

    assert read(ctx.to) == read(ctx.from)
  end

  test "a private detail of an input is not in the file", ctx do
    kase!(ctx.from, "Mail", "a mug for anna@kiln.shop")
    refute body(ctx.from) =~ "anna@"
    assert body(ctx.from) =~ "a mug for"
  end

  test "a case of the same name stays, or is replaced when asked", ctx do
    kase!(ctx.from, "Mugs", "the new mug")
    kase!(ctx.to, "Mugs", "the old mug")
    file = body(ctx.from)

    assert {:ok, %{left: 1}} = CasesFile.import(file, ctx.to, ctx.admin, false)
    assert [%{input: %{"start" => %{"about" => "the old mug"}}}] = examples(ctx.to)

    assert {:ok, %{replaced: 1}} = CasesFile.import(file, ctx.to, ctx.admin, true)
    assert [%{input: %{"start" => %{"about" => "the new mug"}}}] = examples(ctx.to)
  end

  test "one refused case keeps the whole file out, and is named", ctx do
    good = %{
      "name" => "Good",
      "input" => %{"start" => %{}},
      "expect" => [%{"check" => "rule.shape", "options" => %{"step" => "write"}}]
    }

    file =
      JSON.encode!(%{
        "subject" => "workflow.steps",
        "cases" => [
          good,
          %{good | "name" => "Bad", "expect" => [%{"check" => "nobody.knows", "options" => %{}}]}
        ]
      })

    assert {:error, said} = CasesFile.import(file, ctx.to, ctx.admin, false)
    assert unmarked(said) =~ ~s(Nothing was imported. The case "Bad" is refused:)
    assert examples(ctx.to) == []
  end

  test "a file that is not one, or of another subject, says so", ctx do
    for {file, said} <- [
          {"mugs", "This is not a file of eval cases."},
          {~s([]), "This is not a file of eval cases."},
          {~s({"subject": "knowledge.search", "cases": [{"name": "A"}]}),
           "These cases are about something else, so they cannot go in this suite."},
          {~s({"subject": "workflow.steps", "cases": []}), "The file has no case."},
          {~s({"subject": "workflow.steps", "cases": [{"input": {}}]}),
           "Each case of the file needs a name."},
          {~s({"subject": "workflow.steps", "cases": [{"name": "A"}, {"name": "A"}]}),
           "Two cases of the file have the same name."}
        ] do
      assert CasesFile.import(file, ctx.to, ctx.admin, false) == {:error, said}
    end
  end
end
