# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.ValuePickTest do
  @moduledoc """
  "+ Value from a step" and the chips "Uses from earlier steps" and "Gives to later steps" on a
  step's Setup (#155): the window offers what the steps before it give, and a value picked is
  written as `{{path}}` at the end of the setting chosen. The Setup's value chips (#250) put one
  at the caret of the text setting last typed in (the builder's `PbSeoFields` hook, its JS test in
  `mishka_cms_builder`), and the setting's own save keeps it as typed text, one History row.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "inputs" => %{"fields" => [%{"name" => "sku", "type" => "string", "label" => "Its SKU"}]},
    "groups" => [
      %{"key" => "collect", "name" => "Collect", "x" => 40, "y" => 40},
      %{"key" => "tell", "name" => "Tell", "x" => 400, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch the price",
        "settings" => %{"url" => "https://example.com"}
      },
      %{
        "id" => "note",
        "group" => "tell",
        "type" => "flow.log",
        "name" => "Note it",
        "settings" => %{"level" => "info", "message" => "Price for {{input.sku}} "}
      },
      %{
        "id" => "lua",
        "group" => "tell",
        "type" => "script.lua",
        "name" => "Check it",
        "settings" => %{"code" => "return 1"}
      }
    ],
    "pipes" => [%{"from" => "collect", "to" => "tell"}]
  }

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_admin("automation@example.com")
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Price watch", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{workflow: workflow}
  end

  defp live_step(workflow, id),
    do: MishkaCmsBuilder.Graph.get(session(workflow).document, id).data

  @picker ~s|[data-testid=builder-form-value_pick] [id^="search-select-"][id$="-path"]|

  defp opened(view) do
    view |> element("#step-value-pick") |> render_click()
    view |> element(@picker) |> render_hook("relation_focus", %{"filter" => "path"})
    render_async(view)
    view
  end

  defp picked(view, path, label) do
    view
    |> element(@picker)
    |> render_hook("relation_select", %{"filter" => "path", "id" => path, "label" => label})

    view
  end

  test "the chips name what the step reads and what it hands on", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "note"))

    assert view |> element("#step-flow-uses") |> render() =~ "1"
    assert has_element?(view, "#step-flow-uses-list [data-testid=step-flow-path]", "input.sku")

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "fetch"))

    for field <- ~w(status headers body) do
      assert has_element?(
               view,
               "#step-flow-gives-list [data-testid=step-flow-path]",
               "steps.fetch.output.#{field}"
             )
    end

    assert has_element?(view, "#step-flow-uses-list", "It reads nothing from earlier steps.")
  end

  test "+ Value from a step offers the earlier step's output and writes it at the end of the setting",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "note"))
    view = opened(view)

    window = "[data-testid=builder-form-value_pick]"

    assert has_element?(view, "#pb-kind-window[data-pb-modal] " <> window),
           "no key reaches the canvas behind it"

    assert has_element?(view, @picker, "Fetch the price · steps.fetch.output.status · number")
    assert has_element?(view, @picker, "By hand · input · {…}")
    refute has_element?(view, @picker, "steps.note.output")
    assert has_element?(view, "#{window} select[name='form[field]'] option[value=message]")

    view
    |> picked("steps.fetch.output.body", "Fetch the price · steps.fetch.output.body · any")
    |> form("#{window} form", %{"form" => %{"field" => "message"}})
    |> render_submit()

    assert live_step(workflow, "note")["settings"]["message"] ==
             "Price for {{input.sku}} {{steps.fetch.output.body}}"

    refute has_element?(view, window)
    assert has_element?(view, "#step-flow-uses-list", "steps.fetch.output.body")

    assert [%{label: label} | _older] = workflow |> session() |> DocumentSession.entries()
    assert unmarked(label) == ~s({{steps.fetch.output.body}} was added to "Text it writes")
  end

  test "the open list stays in the window's body, and the foot with the button stays in view",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "note"))
    view = opened(view)

    window = "[data-testid=builder-form-value_pick]"

    assert has_element?(
             view,
             ~s|#{window} [data-testid=builder-form-body][data-role="gervaz-panel-body"] [data-role=gervaz-relation-list]|
           )

    refute has_element?(
             view,
             "#{window} [data-testid=builder-form-body] [data-testid=builder-form-save]"
           )

    assert has_element?(
             view,
             "#{window} [data-testid=builder-form-foot] [data-testid=builder-form-save]"
           )
  end

  test "an input the workflow declares is offered by its name, in the window and as a chip", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "fetch"))
    assert has_element?(view, "[data-testid=step-value]", "input.sku")

    assert view |> opened() |> element(@picker) |> render() =~ "input.sku"
  end

  test "a path that starts nowhere a run holds is refused in words", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "note"))
    window = "[data-testid=builder-form-value_pick]"

    html =
      view
      |> opened()
      |> picked("price.body", "price.body")
      |> form("#{window} form", %{"form" => %{"field" => "message"}})
      |> render_submit()

    assert html =~ "A value starts with input, steps, trigger or run"
    assert live_step(workflow, "note")["settings"]["message"] == "Price for {{input.sku}} "
  end

  test "the Setup's value chips name the text settings, and a value put at the caret saves as typed, one History row",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "note"))

    assert has_element?(
             view,
             ~s|#step-values-note[phx-hook=PbSeoFields][data-seo-fields="form[settings][message]"]|
           )

    assert has_element?(view, "#step-setup-note-form [name='form[settings][message]']")

    assert has_element?(
             view,
             ~s|[data-testid=step-value][data-seo-var="{{steps.fetch.output.body}}"]|,
             " · body"
           )

    refute has_element?(view, ~s|[data-testid=step-value][data-seo-var^="{{steps.note"]|)

    past = length(session(workflow).past)

    # What the hook types: the value in place of the caret, between what was there.
    view
    |> form("#step-setup-note-form", %{
      "form" => %{
        "settings" => %{"message" => "Price for {{steps.fetch.output.body}} {{input.sku}} "}
      }
    })
    |> render_change()

    assert live_step(workflow, "note")["settings"]["message"] ==
             "Price for {{steps.fetch.output.body}} {{input.sku}} "

    assert length(session(workflow).past) == past + 1
  end

  test "the first step offers only what the run started with", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "fetch"))

    assert has_element?(view, ~s|#step-values-fetch[data-seo-fields~="form[settings][url]"]|)
    assert has_element?(view, ~s|[data-testid=step-value][data-seo-var="{{input}}"]|)
    refute has_element?(view, ~s|[data-testid=step-value][data-seo-var^="{{steps."]|)
  end

  test "a Lua step's code box takes no value chips; its window still puts one in", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "lua"))

    assert has_element?(view, ~s|#step-values-lua[data-seo-fields=""]|)
    refute has_element?(view, "[data-testid=step-value]")
    assert has_element?(view, "#step-value-pick")
  end
end
