# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.RailFormsTest do
  @moduledoc """
  The typed forms of the Inspector follow the draft: a change made outside them (the code drawer,
  undo, redo) shows at once, while what a person types into them is kept as they type.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.Trust.Gate
  alias MishkaAutomationWeb.Builder.{Code, Document}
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

  defp seconds?(view, value) do
    has_element?(
      view,
      "[id^=step-setup-wait][id$=-form] [name='form[settings][seconds]'][value='#{value}']"
    )
  end

  defp step_code(view, workflow, seconds) do
    {:ok, session} = find_session(workflow.id)
    document = session.document_module.dump(session.document)
    {:ok, text} = Code.part_code({:node, "wait"}, document, %{})
    changed = String.replace(text, ~r/"seconds": \d+/, ~s("seconds": #{seconds}))

    render_hook(view, "part_code_apply", %{
      "part_type" => "node",
      "part_id" => "wait",
      "text" => changed
    })
  end

  defp find_session(id) do
    EditorSessionState.tokens()
    |> Enum.map(&DocumentSession.fetch/1)
    |> Enum.find(&match?({:ok, %{resource_id: ^id}}, &1))
  end

  test "the code drawer's change shows in the Setup at once, and undo and redo bring theirs back",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    assert seconds?(view, 5)

    step_code(view, workflow, 7)
    assert seconds?(view, 7)

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert seconds?(view, 5)

    render_hook(view, "shortcut", %{"key" => "redo"})
    assert seconds?(view, 7)
  end

  test "what is typed in the Setup stays in the same form as it is saved",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))

    view
    |> form("#step-setup-wait-form", %{"form" => %{"settings" => %{"seconds" => "9"}}})
    |> render_change()

    assert has_element?(view, "#step-setup-wait-form [name='form[settings][seconds]'][value='9']")
  end

  test "a step's Guard leaves its tries to the workflow until they are typed",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    view |> element("#step-chip-guard") |> render_click()

    refute has_element?(view, "[id^=step-guard-wait] [name='form[attempts]'][value]")

    view
    |> form("[id^=step-guard-wait][id$=-form]", %{"form" => %{"timeout_seconds" => "60"}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    data = Enum.find(session.document.nodes, &(&1.id == "wait")).data
    assert data["timeout_seconds"] == 60
    refute get_in(data, ["retry", "max_attempts"])
  end

  test "a step's Guard says what the step says of itself, and nothing where it says nothing",
       %{conn: conn, workflow: workflow, admin: admin} do
    guard = fn workflow ->
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
      view |> element("#step-chip-guard") |> render_click()
      view
    end

    refute has_element?(guard.(workflow), "[data-testid=step-own-words]")

    own = %{"effect" => "outside", "publishes" => true, "risk_class" => "payments"}
    draft = update_in(@draft, ["steps", Access.at(0)], &Map.merge(&1, own))

    held =
      create_workflow!(%{name: "Pay", project_id: workflow.project_id, draft: draft},
        actor: admin,
        tenant: workflow.site_id
      )

    assert guard.(held) |> element("[data-testid=step-own-words]") |> render() |> unmarked() =~
             "This step says of itself: It reaches outside the site, It makes something public, " <>
               "Its risk class is Payments. The Code view changes it."

    {:ok, setup, _html} = live(conn, Routes.builder_path(held.id, step: "wait"))
    assert has_element?(setup, "#step-chip-setup[aria-selected=true]")
    assert has_element?(setup, "[data-testid=step-own-words]", "It makes something public")
  end

  test "When a person looks at this step offers the four choices, keeps one, and keeps By the level as none",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    view |> element("#step-chip-guard") |> render_click()

    field = "[id^=step-guard-wait][id$=-form] select[name='form[review]']"
    assert has_element?(view, field <> " option[selected][value=level]")

    for value <- ~w(before result error),
        do: assert(has_element?(view, field <> " option[value=#{value}]"))

    assert render(view) =~ "A step can be stricter than the level, never looser."

    view
    |> form("[id^=step-guard-wait][id$=-form]", %{"form" => %{"review" => "result"}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    assert Enum.find(session.document.nodes, &(&1.id == "wait")).data["review"] == "result"

    view
    |> form("[id^=step-guard-wait][id$=-form]", %{"form" => %{"review" => "level"}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    refute Enum.find(session.document.nodes, &(&1.id == "wait")).data["review"]
  end

  test "a tool step's Guard and the level's drawer say what the level does with its tool",
       %{conn: conn, site: site, admin: admin, workflow: workflow} do
    tools = [{"keep", "knowledge.save", "asks"}, {"look", "runtime:redirect:read", "alone"}]

    steps =
      for {id, tool, _way} <- tools do
        %{
          "id" => id,
          "group" => "main",
          "type" => "cms.tool_call",
          "name" => id,
          "settings" => %{"tool" => tool, "args" => %{}}
        }
      end

    workflow
    |> Ash.Changeset.for_update(:save_draft, %{draft: %{@draft | "steps" => steps}},
      actor: admin,
      tenant: site.id
    )
    |> Ash.update!()
    |> at_level!(2)

    for {id, _tool, way} <- tools do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: id))
      view |> element("#step-chip-guard") |> render_click()
      assert has_element?(view, "[data-testid=step-guard-box][data-way=#{way}]")
    end

    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_click(view, "kind_action", %{"key" => "level"})
    render_async(view)

    assert has_element?(view, "[data-testid=builder-level-asking-step][data-step=keep]")
    refute has_element?(view, "[data-testid=builder-level-asking-step][data-step=look]")
  end

  test "the level's drawer says of each kind of step what the engine's gate does with it", %{
    conn: conn,
    site: site,
    admin: admin,
    workflow: %{project_id: project_id}
  } do
    names = Map.new(MishkaAutomationWeb.Trust.Rules.kinds(), &{&1.key, &1.name})

    for level <- 1..4 do
      workflow =
        %{name: "At #{level}", project_id: project_id, draft: @draft}
        |> create_workflow!(actor: admin, tenant: site.id)
        |> at_level!(level)

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
      render_click(view, "kind_action", %{"key" => "level"})
      assert has_element?(view, "[data-testid=builder-level][data-level='#{level}']")

      for key <- ["risk" | Gate.kinds()] do
        cell = key |> Gate.cells() |> Enum.at(level - 1)
        name = Map.get(names, key, "A step of a risk class")
        way = "[data-testid=builder-level-way]"

        assert has_element?(view, "#{way}[data-way=#{cell}]", words(name))
        refute has_element?(view, "#{way}:not([data-way=#{cell}])", words(name))
      end
    end
  end

  describe "a step's tries set by the Audit" do
    setup %{site: site, admin: admin, workflow: workflow} do
      post = %{
        "id" => "send",
        "group" => "main",
        "type" => "http",
        "name" => "Send the order",
        "settings" => %{"url" => "https://example.com/orders", "method" => "POST"}
      }

      draft = %{@draft | "steps" => [post]}

      workflow =
        workflow
        |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, actor: admin, tenant: site.id)
        |> Ash.update!()

      %{workflow: workflow}
    end

    defp tries?(view, value),
      do: has_element?(view, "[id^=step-guard-send] [name='form[attempts]'][value='#{value}']")

    test "show in the Guard after Try it once, also after a reload, and an emptied Tries is the workflow's again",
         %{conn: conn, workflow: workflow} do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "send"))

      render_hook(view, "audit_fix", %{
        "rule" => "repeat_unsafe",
        "fix" => "once",
        "targets" => "node:send",
        "id" => "send"
      })

      {:ok, session} = find_session(workflow.id)

      assert get_in(Enum.find(session.document.nodes, &(&1.id == "send")).data, [
               "retry",
               "max_attempts"
             ]) == 1

      view |> element("#step-chip-guard") |> render_click()
      assert tries?(view, 1)

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "send"))
      view |> element("#step-chip-guard") |> render_click()
      assert tries?(view, 1)

      view
      |> form("[id^=step-guard-send][id$=-form]", %{
        "form" => %{"attempts" => "", "timeout_seconds" => "60"}
      })
      |> render_change()

      {:ok, session} = find_session(workflow.id)

      refute get_in(Enum.find(session.document.nodes, &(&1.id == "send")).data, [
               "retry",
               "max_attempts"
             ])

      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "send"))
      view |> element("#step-chip-guard") |> render_click()
      assert has_element?(view, "[id^=step-guard-send] [name='form[attempts]']")
      refute tries?(view, 1)
    end

    test "show in the Guard when a change put them as a whole map", %{
      conn: conn,
      workflow: workflow
    } do
      {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "send"))
      {:ok, session} = find_session(workflow.id)

      {:ok, _session} =
        DocumentSession.apply_ops(
          session.token,
          [%{kind: :set_data, id: "send", path: ["retry"], value: %{"max_attempts" => 2}}],
          "A plugin's change"
        )

      view |> element("#step-chip-guard") |> render_click()
      assert tries?(view, 2)
    end
  end

  test "a group's note is saved in the draft as it is typed and shows on the group in the canvas",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))

    view
    |> form("[id^=group-setup-main][id$=-form]", %{"form" => %{"note" => "  Checks fail: redo  "}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    assert [%{"note" => "Checks fail: redo"}] = Document.to_draft(session.document)["groups"]

    assert view |> element("#pb-graph-container-main [data-testid=group-note]") |> render() =~
             "Checks fail: redo"

    view
    |> form("[id^=group-setup-main][id$=-form]", %{"form" => %{"note" => ""}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    refute Map.has_key?(hd(Document.to_draft(session.document)["groups"]), "note")
    refute has_element?(view, "[data-testid=group-note]")
  end

  test "a group's rules show in words in its tab and on its badge as they are chosen",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, group: "main"))
    refute has_element?(view, "[data-testid=group-own-rules]")

    view
    |> form("[id^=group-setup-main][id$=-form]", %{
      "form" => %{"retry_times" => "2", "retry_then" => "ask"}
    })
    |> render_change()

    own = view |> element("[data-testid=group-own-rules]") |> render()
    assert own =~ "retry 2"
    assert own =~ "then ask a person"
    assert has_element?(view, "[data-testid=group-mode][title*='retry 2']")
  end

  test "a step's If it still fails is saved in the draft, and set back to its group's rules",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    view |> element("#step-chip-guard") |> render_click()

    assert has_element?(
             view,
             "[id^=step-guard-wait] select[name='form[fallback]'] option[value=ask]"
           )

    view
    |> form("[id^=step-guard-wait][id$=-form]", %{"form" => %{"fallback" => "carry_on"}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    assert Enum.find(session.document.nodes, &(&1.id == "wait")).data["fallback"] == "carry_on"
    assert [%{"fallback" => "carry_on"}] = Document.to_draft(session.document)["steps"]

    view
    |> form("[id^=step-guard-wait][id$=-form]", %{"form" => %{"fallback" => ""}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    refute Enum.find(session.document.nodes, &(&1.id == "wait")).data["fallback"]
  end

  test "a step added beside others of its type gets a name of its own", %{
    conn: conn,
    workflow: workflow
  } do
    {:ok, _view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    {:ok, session} = find_session(workflow.id)
    entry = %{type: "delay", label: "Wait"}

    {:ok, first} = Document.new_node(entry, session.document, %{})
    document = %{session.document | nodes: [Map.put(first, "id", "a") | session.document.nodes]}
    {:ok, second} = Document.new_node(entry, document, %{})
    assert [first["label"], second["label"]] == ["Wait 2", "Wait 3"]
  end

  test "a step's Sandbox says what the sandbox does with it and keeps the answer typed",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    view |> element("#step-chip-sandbox") |> render_click()

    assert view |> element("[data-testid=sandbox-ready]") |> render() =~ "waits for real"
    refute has_element?(view, "[id^=step-sandbox-wait] [name='form[outcome]']")

    view
    |> form("[id^=step-sandbox-wait][id$=-form]", %{"form" => %{"mode" => "answer"}})
    |> render_change()

    view
    |> form("[id^=step-sandbox-wait][id$=-form]", %{
      "form" => %{"mode" => "answer", "outcome" => "ok", "output" => ~s({"waited": false})}
    })
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    data = Enum.find(session.document.nodes, &(&1.id == "wait")).data

    assert MishkaAutomation.Shapes.to_data(data["sandbox"]) == %{
             "mode" => "answer",
             "outcome" => "ok",
             "output" => %{"waited" => false}
           }

    assert view |> element("[data-testid=sandbox-ready]") |> render() =~ "answers &quot;ok&quot;"

    view
    |> form("[id^=step-sandbox-wait][id$=-form]", %{"form" => %{"mode" => "record"}})
    |> render_change()

    {:ok, session} = find_session(workflow.id)
    refute Enum.find(session.document.nodes, &(&1.id == "wait")).data["sandbox"]
  end

  test "the outcome Answer with my outcome shows is the one it saves, also after another choice",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))
    view |> element("#step-chip-sandbox") |> render_click()

    choose = fn values ->
      view
      |> form("[id^=step-sandbox-wait][id$=-form]", %{"form" => values})
      |> render_change()

      {:ok, session} = find_session(workflow.id)
      data = Enum.find(session.document.nodes, &(&1.id == "wait")).data
      saved = MishkaAutomation.Shapes.to_data(data["sandbox"] || %{})["outcome"]
      {saved, chosen_outcome(view)}
    end

    assert {"ok", "ok"} = choose.(%{"mode" => "answer"})
    assert view |> element("[data-testid=sandbox-ready]") |> render() =~ "answers &quot;ok&quot;"
    assert {"error", "error"} = choose.(%{"mode" => "answer", "outcome" => "error"})
    assert {nil, nil} = choose.(%{"mode" => "record"})
    assert {"error", "error"} = choose.(%{"mode" => "answer"})
  end

  # The option the browser shows in the Outcome select: the marked one, else the first.
  defp chosen_outcome(view) do
    select =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[id^=step-sandbox-wait] select[name='form[outcome]']")

    marked = select |> LazyHTML.query("option[selected]") |> LazyHTML.attribute("value")

    List.first(marked) ||
      select |> LazyHTML.query("option") |> LazyHTML.attribute("value") |> List.first()
  end

  test "Rename opens the builder's name field over the Inspector's name, in the browser, no window",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: "wait"))

    [click] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#step-rename")
      |> LazyHTML.attribute("phx-click")

    assert click =~ "pb:graph-rename"
    assert click =~ "#pb-kind-inspector-name"
    refute click =~ "push"

    assert has_element?(
             view,
             "#pb-kind-inspector-name[data-rename-id=wait][data-rename-type=node]"
           )

    render_hook(view, "tree_rename", %{"type" => "node", "id" => "wait", "value" => "Pause"})
    assert has_element?(view, "#pb-kind-inspector-name", "Pause")
  end

  test "the publish window lists what the publish changes and the Audit's warnings before it asks",
       %{conn: conn, workflow: workflow} do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_hook(view, "stage_publish", %{})

    window = view |> element("[data-testid=builder-publish-window]") |> render()
    assert unmarked(window) =~ "Nothing is live yet"
    assert unmarked(window) =~ "Adds 1 step: Wait"
    assert unmarked(window) =~ "Never tried in the sandbox"
    assert unmarked(window) =~ "What changed"

    checks =
      window
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=publish-check]")

    assert LazyHTML.attribute(checks, "data-level") == ~w(ok ok ok ok)
    assert LazyHTML.text(checks) =~ "Every step has what it needs"
    assert LazyHTML.text(checks) =~ "No outside action without a person"
  end
end
