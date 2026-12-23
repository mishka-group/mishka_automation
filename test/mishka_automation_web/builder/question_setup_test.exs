# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.QuestionSetupTest do
  @moduledoc """
  An Ask a question step builds the form a person fills in field by field in its Setup, and a
  new one starts with one required answer field, so the step can be made ready from the editor.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomationWeb.Builder.Document
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 5}
      }
    ]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Walk", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow, admin: admin}
  end

  defp find_session(id) do
    EditorSessionState.tokens()
    |> Enum.map(&DocumentSession.fetch/1)
    |> Enum.find(&match?({:ok, %{resource_id: ^id}}, &1))
  end

  test "a new question has one required answer field and no problem with its form",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:question", "container" => "main"})

    view |> element("#pb-graph-node-question") |> render_click()
    form = "#step-setup-question-form"

    assert has_element?(view, "#{form} [name='form[form_fields][0][name]'][value=answer]")
    refute has_element?(view, "#{form} [name='form[settings][form]']")

    {:ok, %{document: document}} = find_session(workflow.id)
    graph = MishkaCmsBuilder.Graph.dump(document)

    refute Enum.any?(
             Document.problems(graph, %{}),
             &(&1[:node] == "question" and &1.message =~ "form")
           )

    view
    |> element("#{form} [phx-click=add_nested][phx-value-field=form_fields]")
    |> render_click()

    view
    |> form(form, %{
      "form" => %{
        "form_fields" => %{
          "0" => %{
            "name" => "answer",
            "label" => "Answer",
            "type" => "text",
            "required" => "true"
          },
          "1" => %{
            "name" => "score",
            "label" => "Score",
            "type" => "integer",
            "required" => "false"
          }
        }
      }
    })
    |> render_change()

    {:ok, %{document: document}} = find_session(workflow.id)
    question = Enum.find(document.nodes, &(&1.id == "question"))

    assert [
             %{"name" => "answer", "type" => "text", "required" => true},
             %{"name" => "score", "label" => "Score", "type" => "integer", "required" => false}
           ] = fields(question)

    view
    |> element(
      "#{form} [phx-click=remove_nested][phx-value-field=form_fields][phx-value-index='1']"
    )
    |> render_click()

    {:ok, %{document: document}} = find_session(workflow.id)
    question = Enum.find(document.nodes, &(&1.id == "question"))
    assert [%{"name" => "answer"}] = fields(question)
  end

  test "a question asks for a list, whose item's fields are made under it", ctx do
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:question", "container" => "main"})

    view |> element("#pb-graph-node-question") |> render_click()
    form = "#step-setup-question-form"
    inner = "[phx-value-field=form_fields][phx-value-index='0'][phx-value-sub=fields]"
    list = %{"name" => "guests", "label" => "Guests", "type" => "list", "required" => "true"}

    typed = fn row ->
      view |> form(form, %{"form" => %{"form_fields" => %{"0" => row}}}) |> render_change()
    end

    typed.(list)
    view |> element("#{form} [phx-click=add_key_row]#{inner}") |> render_click()
    guest = %{"name" => "guest", "label" => "Guest", "type" => "string", "required" => "true"}
    typed.(Map.put(list, "fields", %{"0" => guest}))

    assert [%{"name" => "guests", "type" => "list", "required" => true} = guests] =
             asked(ctx.workflow)

    assert [%{"name" => "guest", "label" => "Guest", "type" => "string", "required" => true}] =
             guests["fields"]

    view |> element("#{form} [phx-click=remove_key_row]#{inner}") |> render_click()
    assert [%{"name" => "guests"} = guests] = asked(ctx.workflow)
    assert guests["fields"] in [nil, []]
  end

  defp asked(workflow) do
    {:ok, %{document: document}} = find_session(workflow.id)
    document.nodes |> Enum.find(&(&1.id == "question")) |> fields()
  end

  # The open document keeps a step's data with the keys its op cast; the draft writes them as text.
  defp fields(node),
    do: node.data |> Jason.encode!() |> Jason.decode!() |> get_in(["settings", "form", "fields"])

  test "an approval's evidence is written row by row in its Setup, and taken out again",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))

    view
    |> element("#pb-graph")
    |> render_hook("graph_drop", %{"entry" => "steps:approval", "container" => "main"})

    view |> element("#pb-graph-node-approval") |> render_click()
    form = "#step-setup-approval-form"

    view
    |> element("#{form} [phx-click=add_nested][phx-value-field=evidence]")
    |> render_click()

    view
    |> form(form, %{
      "form" => %{
        "settings" => %{"prompt" => "Publish it?", "risk" => "Everyone reads it."},
        "evidence" => %{"0" => %{"label" => "Waited", "value" => "{{steps.wait.output}}"}}
      }
    })
    |> render_change()

    assert %{
             "prompt" => "Publish it?",
             "risk" => "Everyone reads it.",
             "evidence" => [%{"label" => "Waited", "value" => "{{steps.wait.output}}"}]
           } = settings(workflow.id, "approval")

    view
    |> element("#{form} [phx-click=remove_nested][phx-value-field=evidence][phx-value-index='0']")
    |> render_click()

    kept = settings(workflow.id, "approval")
    assert kept["risk"] == "Everyone reads it."
    assert kept["evidence"] in [nil, []]
  end

  defp settings(workflow_id, step) do
    {:ok, %{document: document}} = find_session(workflow_id)

    document.nodes
    |> Enum.find(&(&1.id == step))
    |> Map.fetch!(:data)
    |> JSON.encode!()
    |> JSON.decode!()
    |> Map.fetch!("settings")
  end

  test "an approval's Setup has no form to build" do
    assert {:ok, defaults} = MishkaAutomation.Builder.Typed.setup_defaults("approval", %{})
    refute MishkaAutomation.Builder.AskSetup.question?(%{defaults: defaults})
    refute :form in Enum.map(MishkaAutomation.Builder.Typed.ask_keys(defaults), & &1[:name])

    assert {:ok, defaults} = MishkaAutomation.Builder.Typed.setup_defaults("question", %{})
    assert MishkaAutomation.Builder.AskSetup.question?(%{defaults: defaults})
  end

  test "an approval's and a question's Setup ask the card's own words, each optional" do
    for type <- ["approval", "question"] do
      assert {:ok, defaults} = MishkaAutomation.Builder.Typed.setup_defaults(type, %{})
      keys = Map.new(MishkaAutomation.Builder.Typed.ask_keys(defaults), &{&1[:name], &1})

      for name <- [:title, :subject, :body, :look_text, :look_code, :risk] do
        assert %{required: false} = Map.new(keys[name])
      end

      assert keys[:subject][:label] == "What it wants to do"
      assert keys[:body][:type] == :textarea
      assert keys[:look_code][:label] == "Look at it: code or data"
      assert keys[:risk][:label] == "What a yes leads to"
    end
  end

  test "an unset On timeout opens on its default, and a chosen one is kept" do
    assert {:ok, %{settings: %{"on_timeout" => "reject"}}} =
             MishkaAutomation.Builder.Typed.setup_defaults("question", %{"prompt" => "Why?"})

    assert {:ok, %{settings: %{"on_timeout" => "fail"}}} =
             MishkaAutomation.Builder.Typed.setup_defaults("question", %{on_timeout: "fail"})
  end
end
