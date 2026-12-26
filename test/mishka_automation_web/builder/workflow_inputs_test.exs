# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.WorkflowInputsTest do
  @moduledoc """
  The workflow's inputs are set in a form on the builder's Workflow tab (#132): fields added,
  renamed, moved and removed, one undo step each; the sandbox dialog reads the new shape at once,
  and the Audit refuses a shape the input schema refuses.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.WorkflowInputs
  alias MishkaAutomationWeb.Builder.{Audit, Document, Preview}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{DocumentSession, Graph}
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

  @form "[id^=workflow-inputs-draft][id$=-form]"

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

  defp session(workflow) do
    EditorSessionState.tokens()
    |> Enum.map(&DocumentSession.fetch/1)
    |> Enum.find(&match?({:ok, %{resource_id: id}} when id == workflow.id, &1))
    |> elem(1)
  end

  defp names(workflow) do
    workflow
    |> session()
    |> Map.fetch!(:document)
    |> WorkflowInputs.of()
    |> WorkflowInputs.fields()
    |> Enum.map(& &1["name"])
  end

  defp type(view, rows) do
    view
    |> form(@form, %{"form" => %{"fields" => rows}})
    |> render_change()
  end

  defp add(view),
    do:
      view |> element("#{@form} [phx-click=add_nested][phx-value-field=fields]") |> render_click()

  defp remove(view, at) do
    view
    |> element(
      "#{@form} [phx-click=remove_nested][phx-value-field=fields][phx-value-index='#{at}']"
    )
    |> render_click()
  end

  test "fields are added, renamed and removed as they are typed, one undo step each, and the sandbox dialog reads them",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})
    assert has_element?(view, @form)

    assert Preview.defaults(session(workflow)).input_rows == [
             %{name: "input", placeholder: "value", label: "Input", optional?: true}
           ]

    add(view)
    assert WorkflowInputs.of(session(workflow).document) == nil, "a row with no name is left out"

    type(view, %{
      "0" => %{"name" => "order_id", "label" => "Order", "type" => "string", "required" => "true"}
    })

    assert names(workflow) == ["order_id"]
    assert session(workflow).last_entry.label == MishkaAutomation.Builder.Typed.inputs_label()

    add(view)

    type(view, %{
      "0" => %{"name" => "order_id", "label" => "Order", "type" => "string", "required" => "true"},
      "1" => %{"name" => "count", "label" => "", "type" => "integer", "default" => "3"}
    })

    inputs = WorkflowInputs.of(session(workflow).document)

    assert [
             %{"name" => "order_id", "required" => true},
             %{"name" => "count", "label" => "count", "default" => 3}
           ] = inputs["fields"]

    assert {:ok, _shape} = MishkaAutomation.Schema.builder(inputs)

    assert Enum.map(Preview.defaults(session(workflow)).input_rows, & &1.name) == [
             "order_id",
             "count"
           ]

    assert Document.to_draft(session(workflow).document)["inputs"] == inputs

    type(view, %{
      "0" => %{"name" => "order", "label" => "Order", "type" => "string", "required" => "true"},
      "1" => %{"name" => "count", "label" => "count", "type" => "integer", "default" => "3"}
    })

    assert names(workflow) == ["order", "count"]

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert names(workflow) == ["order_id", "count"]
    assert has_element?(view, "#{@form} [name='form[fields][0][name]'][value=order_id]")

    remove(view, 0)
    assert names(workflow) == ["count"]

    remove(view, 0)
    assert WorkflowInputs.of(session(workflow).document) == nil

    assert Preview.defaults(session(workflow)).input_rows == [
             %{name: "input", placeholder: "value", label: "Input", optional?: true}
           ]
  end

  # The rows of what one item of the field at `at` holds.
  defp add_inner(view, at) do
    view
    |> element("#{@form} [phx-click=add_key_row][phx-value-index='#{at}'][phx-value-sub=fields]")
    |> render_click()
  end

  defp remove_inner(view, at, row) do
    view
    |> element(
      "#{@form} [phx-click=remove_key_row][phx-value-index='#{at}'][phx-value-sub=fields][phx-value-row='#{row}']"
    )
    |> render_click()
  end

  defp inner(workflow) do
    workflow
    |> session()
    |> Map.fetch!(:document)
    |> WorkflowInputs.of()
    |> WorkflowInputs.fields()
    |> Enum.find(&(&1["type"] == "list"))
    |> WorkflowInputs.item_rows()
  end

  test "a list of addresses is asked for with the form alone, and a loop goes over each", ctx do
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})

    list = %{
      "name" => "addresses",
      "label" => "Addresses",
      "type" => "list",
      "required" => "true"
    }

    add(view)
    type(view, %{"0" => %{list | "type" => "string"}})
    refute has_element?(view, "#{@form} [phx-click=add_key_row]"), "a text holds no fields"

    type(view, %{"0" => list})
    add_inner(view, 0)

    address = %{
      "name" => "address",
      "label" => "Address",
      "type" => "string",
      "required" => "true"
    }

    type(view, %{"0" => Map.put(list, "fields", %{"0" => address})})
    add_inner(view, 0)
    note = %{"name" => "note", "label" => "", "type" => "text"}
    type(view, %{"0" => Map.put(list, "fields", %{"0" => address, "1" => note})})

    assert [
             %{"name" => "address", "label" => "Address", "required" => true},
             %{"name" => "note", "label" => "note", "type" => "text", "required" => false}
           ] = inner(ctx.workflow)

    remove_inner(view, 0, 1)
    assert [%{"name" => "address"}] = inner(ctx.workflow)

    render_hook(view, "undo", %{})
    assert [%{"name" => "address"}, %{"name" => "note"}] = inner(ctx.workflow)
    assert has_element?(view, "#{@form} [name='form[fields][0][fields][1][name]'][value=note]")
    remove_inner(view, 0, 1)

    assert [%{name: "addresses", kind: :lines, placeholder: ~s([{"address":"…"}])}] =
             Preview.defaults(session(ctx.workflow)).input_rows

    inputs = WorkflowInputs.of(session(ctx.workflow).document)

    loop = %{
      "meta" => %{"name" => "Each address"},
      "triggers" => [%{"type" => "manual"}],
      "inputs" => inputs,
      "groups" => [
        %{
          "key" => "each",
          "name" => "Each",
          "mode" => "for_each",
          "rules" => %{"items" => "input.addresses", "lane" => "item"}
        }
      ],
      "steps" => [
        %{
          "id" => "say",
          "group" => "each",
          "type" => "flow.log",
          "name" => "Say",
          "settings" => %{"message" => "To {{item.address}}"}
        }
      ]
    }

    opts = [actor: ctx.admin, tenant: ctx.site.id]
    workflow = published_workflow!(%{project_id: ctx.workflow.project_id, draft: loop}, opts)
    typed = %{"addresses" => ~s([{"address": "ada@shop.test"}, {"address": "sam@shop.test"}])}
    run = start_run!(%{workflow_id: workflow.id, input: typed}, opts)
    drain()

    assert %{state: :succeeded} =
             Ash.get!(MishkaAutomation.Run, run.id, tenant: ctx.site.id, authorize?: false)

    lines =
      MishkaAutomation.RunEvent
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.message)

    assert "Say: To ada@shop.test" in lines
    assert "Say: To sam@shop.test" in lines
  end

  test "the choices of a field are typed one on each line, and one that stays keeps its value",
       ctx do
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(ctx.workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})
    length = %{"name" => "length", "label" => "Length", "type" => "select"}

    add(view)
    type(view, %{"0" => %{length | "type" => "string"}})
    refute has_element?(view, "#{@form} textarea"), "a text has no choices"

    type(view, %{"0" => length})
    type(view, %{"0" => Map.put(length, "choices", "Short\nVery long")})

    options = fn ->
      hd(WorkflowInputs.fields(WorkflowInputs.of(session(ctx.workflow).document)))["options"]
    end

    assert options.() == [
             %{"value" => "short", "label" => "Short"},
             %{"value" => "very_long", "label" => "Very long"}
           ]

    type(view, %{"0" => Map.put(length, "choices", "Medium\nShort\n\n")})
    assert Enum.map(options.(), & &1["value"]) == ["medium", "short"]
    assert has_element?(view, "#{@form} textarea", "Medium")

    render_hook(view, "undo", %{})
    assert Enum.map(options.(), & &1["value"]) == ["short", "very_long"]
  end

  test "a workflow made from a template is tried with the template's own sample",
       %{conn: conn, admin: admin, site: site} = ctx do
    workflow =
      MishkaAutomation.create_from_template!(
        "review_pull",
        %{answers: %{"repo" => "acme/mugs"}, project_id: ctx.workflow.project_id},
        actor: admin,
        tenant: site.id
      )

    {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id))
    defaults = Preview.defaults(session(workflow))

    assert %{"title" => _title, "draft" => false} = defaults.input_given["pull_request"]
    assert JSON.decode!(defaults.input["pull_request"]) == defaults.input_given["pull_request"]
    assert %{kind: :lines} = Enum.find(defaults.input_rows, &(&1.name == "pull_request"))
  end

  test "a field moves up and down by its press, one undo step, and the form opens on the new order",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})
    add(view)
    add(view)

    type(view, %{
      "0" => %{"name" => "first", "type" => "string"},
      "1" => %{"name" => "second", "type" => "string"}
    })

    assert has_element?(view, "[data-input=first] [data-testid=workflow-rail-input-up][disabled]")

    view |> element("[data-input=second] [data-testid=workflow-rail-input-up]") |> render_click()
    assert names(workflow) == ["second", "first"]
    assert session(workflow).last_entry.label == "Moved an input"
    assert has_element?(view, "#{@form} [name='form[fields][0][name]'][value=second]")

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert names(workflow) == ["first", "second"]
    assert has_element?(view, "#{@form} [name='form[fields][0][name]'][value=first]")
  end

  test "the Audit refuses a shape the input schema refuses" do
    draft =
      Map.put(@draft, "inputs", %{
        "fields" => [
          %{"name" => "Order Id", "label" => "Order", "type" => "string"},
          %{"name" => "tier", "label" => "Tier", "type" => "select"}
        ]
      })

    assert {:error, _refused} = MishkaAutomation.Schema.builder(draft["inputs"])

    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    found = graph |> Graph.dump() |> Audit.findings(%{})

    assert [inputs] = Enum.filter(found, &(&1.rule == "inputs"))
    assert inputs.level == :error
    assert inputs.message =~ "What a run starts with"
  end

  describe "rows" do
    test "a renamed field keeps what it holds beyond the form, a field of a new type keeps only its help" do
      stored = %{
        "fields" => [
          %{
            "name" => "tier",
            "label" => "Tier",
            "type" => "select",
            "help" => "Pick one",
            "options" => [%{"value" => "gold", "label" => "Gold"}]
          }
        ]
      }

      assert %{"fields" => [renamed]} =
               WorkflowInputs.from_rows(
                 %{"0" => %{"name" => "level", "type" => "select"}},
                 stored
               )

      assert renamed["options"] == [%{"value" => "gold", "label" => "Gold"}]
      assert renamed["label"] == "level"

      assert %{"fields" => [retyped]} =
               WorkflowInputs.from_rows([%{"name" => "tier", "type" => "string"}], stored)

      note = %{"value" => "g1", "label" => "Gold", "note" => "Best"}
      noted = put_in(stored, ["fields", Access.at(0), "options"], [note])

      assert %{"fields" => [%{"options" => [^note, silver, arabic]}]} =
               WorkflowInputs.from_rows(
                 [
                   %{
                     "name" => "tier",
                     "type" => "select",
                     "choices" => "Gold\nSilver\n\u0630\u0647\u0628"
                   }
                 ],
                 noted
               )

      assert %{"value" => "silver"} = silver
      assert %{"value" => "choice_3"} = arabic

      assert Map.take(retyped, ~w(help options)) == %{"help" => "Pick one"}
      assert WorkflowInputs.from_rows([%{"name" => " "}], stored) == nil
      assert WorkflowInputs.moved(stored, 0, -1) == stored
    end
  end
end
