# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.StartsTest do
  @moduledoc """
  Several starts in the builder: "Add another start" adds a start group with its trigger as one
  undo step, a Triggers tile sets the chosen start only, "Remove this start" takes one away as
  one undo step and names first the lines that meet into it, the Workflow tab lists the starts,
  and the Preview begins its run at the start it is given.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin

  require Ash.Query

  alias MishkaAutomation.Run
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomationWeb.Builder.{Document, Live, Preview}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState

  @one %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
    "steps" => [
      %{
        "id" => "wait",
        "group" => "main",
        "type" => "delay",
        "name" => "Wait",
        "settings" => %{"seconds" => 1}
      }
    ]
  }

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

  defp workflow!(%{admin: admin, project: project, site: site}, draft) do
    create_workflow!(%{name: "Starts", project_id: project.id, draft: draft},
      actor: admin,
      tenant: site.id
    )
  end

  # Two starts: the main one in Main, a webhook in Refunds; `pipes` join their lines.
  defp two_starts(pipes) do
    step = fn id, group ->
      %{
        "id" => id,
        "group" => group,
        "type" => "delay",
        "name" => id,
        "settings" => %{"seconds" => 1}
      }
    end

    %{
      "triggers" => [
        %{"type" => "manual"},
        %{"type" => "manual", "key" => "trigger_2", "group" => "back"}
      ],
      "groups" => [
        %{"key" => "main", "name" => "Main", "x" => 40, "y" => 40},
        %{"key" => "back", "name" => "Refunds", "x" => 40, "y" => 400}
      ],
      "steps" => [step.("wait", "main"), step.("refund", "back")],
      "pipes" => pipes
    }
  end

  defp part(workflow, id), do: Enum.find(session(workflow).document.nodes, &(&1.id == id))
  defp group(workflow, id), do: Enum.find(session(workflow).document.containers, &(&1.id == id))

  defp choose(view, id) do
    view
    |> element("#pb-graph")
    |> render_hook("select", %{"type" => "node", "id" => id})
  end

  defp press(view, entry), do: render_hook(view, "add_entry", %{"key" => "steps:" <> entry})

  test "Add another start adds a start group with its trigger as one undo step", ctx do
    workflow = workflow!(ctx, @one)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    before = length(session(workflow).past)

    press(view, "trigger.start")

    assert %{container: "start_2", type: "trigger", label: "By hand"} =
             part(workflow, "trigger_2")

    assert %{label: "Start 2", parent: nil} = group(workflow, "start_2")
    assert group(workflow, "start_2").y > group(workflow, "main").y
    assert length(session(workflow).past) == before + 1
    assert unmarked(hd(session(workflow).past).label) == "Added a start"

    render_hook(view, "shortcut", %{"key" => "undo"})

    assert is_nil(part(workflow, "trigger_2")) and is_nil(group(workflow, "start_2"))
    assert part(workflow, "trigger")
  end

  test "a Triggers tile sets the chosen start only, else the main one", ctx do
    workflow = workflow!(ctx, two_starts([]))
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

    choose(view, "refund")
    press(view, "trigger.schedule")

    assert unmarked(part(workflow, "trigger_2").label) == "Schedule"
    assert unmarked(part(workflow, "trigger").label) == "By hand"
    assert unmarked(hd(session(workflow).past).label) == ~s("Refunds" starts: Schedule)

    render_hook(view, "select", %{})
    press(view, "trigger.webhook")

    assert unmarked(part(workflow, "trigger").label) == "Webhook"
    assert unmarked(part(workflow, "trigger_2").label) == "Schedule"
  end

  test "Remove this start takes a start group and its trigger away as one undo step", ctx do
    workflow = workflow!(ctx, @one)
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    press(view, "trigger.start")
    before = length(session(workflow).past)

    choose(view, "trigger")
    refute has_element?(view, "#trigger-remove-start")

    choose(view, "trigger_2")
    view |> element("#trigger-remove-start") |> render_click()

    assert is_nil(part(workflow, "trigger_2")) and is_nil(group(workflow, "start_2"))
    assert length(session(workflow).past) == before + 1
    refute has_element?(view, "[data-testid=builder-remove-start]")

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert part(workflow, "trigger_2") && group(workflow, "start_2")
  end

  test "a start alone in its group takes the group and its line away, and the steps it led to stay",
       ctx do
    draft = two_starts([%{"from" => "start_2", "to" => "back", "kind" => "always"}])
    alone = %{"key" => "start_2", "name" => "Start 2", "x" => 40, "y" => 700}
    [main, second] = draft["triggers"]

    workflow =
      workflow!(ctx, %{
        draft
        | "groups" => draft["groups"] ++ [alone],
          "triggers" => [main, %{second | "group" => "start_2"}]
      })

    assert {:error, errors} = Draft.definition(%{workflow.draft | "pipes" => []})
    assert [%{message: said}] = Enum.filter(errors, &(&1[:trigger] == 2))
    assert unmarked(said) == ~s("Start 2" has no step to start at.)

    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    before = length(session(workflow).past)
    choose(view, "trigger_2")
    view |> element("#trigger-remove-start") |> render_click()

    assert is_nil(part(workflow, "trigger_2")) and is_nil(group(workflow, "start_2"))
    assert session(workflow).document.edges == []
    assert part(workflow, "refund").container == "back"
    assert length(session(workflow).past) == before + 1

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert part(workflow, "trigger_2") && group(workflow, "start_2")
    assert match?([_line], session(workflow).document.edges)
  end

  test "removing a start another line meets into names that line first", ctx do
    workflow = workflow!(ctx, two_starts([%{"from" => "main", "to" => "back", "kind" => "meet"}]))
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

    choose(view, "trigger_2")
    view |> element("#trigger-remove-start") |> render_click()

    assert part(workflow, "trigger_2")

    assert view
           |> element("[data-testid=builder-remove-start]")
           |> render()
           |> LazyHTML.from_fragment()
           |> LazyHTML.query("[data-testid=builder-remove-start-line]")
           |> LazyHTML.text()
           |> String.trim() == "Main"

    scrolls = "[data-testid=builder-remove-start-body].overflow-y-auto"
    assert has_element?(view, scrolls <> " [data-testid=builder-remove-start-line]")
    refute has_element?(view, scrolls <> " button"), "its buttons always show"

    window = "[data-testid=builder-remove-start][data-pb-modal]"

    assert has_element?(view, window, "the Audit names them"),
           "no key reaches the canvas behind it"

    asked = view |> element("[data-testid=builder-remove-start]") |> render()
    asked = LazyHTML.from_fragment(asked)
    keeps = asked |> LazyHTML.query("[data-testid=builder-remove-start-keep]")
    beside = asked |> LazyHTML.query("[role=dialog]") |> LazyHTML.attribute("phx-click-away")
    assert beside == LazyHTML.attribute(keeps, "phx-click"), "a press beside it keeps the start"

    view |> element("[data-testid=builder-remove-start-keep]") |> render_click()
    refute has_element?(view, "[data-testid=builder-remove-start]")
    assert part(workflow, "trigger_2")

    before = length(session(workflow).past)
    view |> element("#trigger-remove-start") |> render_click()
    view |> element("[data-testid=builder-remove-start-confirm]") |> render_click()

    assert is_nil(part(workflow, "trigger_2"))
    assert %{label: "Refunds"} = group(workflow, "back")
    assert part(workflow, "refund").container == "back"
    assert session(workflow).document.edges == []
    assert length(session(workflow).past) == before + 1

    draft = session(workflow).document |> MishkaCmsBuilder.Graph.dump() |> Document.to_draft()
    assert {:ok, _draft} = Draft.builder(draft)

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert part(workflow, "trigger_2") && match?([_meet], session(workflow).document.edges)
  end

  test "the canvas never removes or moves a start's trigger by hand", ctx do
    workflow = workflow!(ctx, two_starts([]))
    {:ok, _view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    token = session(workflow).token

    assert {:error, said} =
             DocumentSession.apply_op(token, %{"kind" => "remove_node", "id" => "trigger_2"})

    assert said =~ "Remove a start from its Step tab."

    assert {:error, _main} =
             DocumentSession.apply_op(token, %{"kind" => "remove_node", "id" => "trigger"})

    assert {:error, _moved} =
             DocumentSession.apply_op(token, %{
               "kind" => "move_node",
               "id" => "trigger_2",
               "container" => "main"
             })
  end

  test "the Workflow tab lists the starts, the main one first", ctx do
    workflow = workflow!(ctx, two_starts([]))
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    render_hook(view, "set_left_tab", %{"tab" => "inspector"})

    starts =
      view
      |> element("[data-testid=workflow-rail-starts]")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("li")
      |> Enum.map(&(&1 |> LazyHTML.attribute("data-start") |> hd()))

    assert starts == ["trigger", "trigger_2"]
  end

  describe "the Preview's try window" do
    defp try_window(view) do
      render_hook(view, "preview_toggle", %{})
      assert has_element?(view, "[data-testid=builder-preview-window]")
      view
    end

    defp start_chosen?(view, key),
      do:
        has_element?(
          view,
          "[data-testid=builder-preview-window] select[name='form[start_key]'] option[selected][value=#{key}]"
        )

    test "opens on the start of the chosen trigger or start group, else the main one", ctx do
      workflow = workflow!(ctx, two_starts([]))
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

      choose(view, "trigger_2")
      assert view |> try_window() |> start_chosen?("trigger_2")

      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, group: "back"))
      assert view |> try_window() |> start_chosen?("trigger_2")

      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, step: "refund"))
      assert view |> try_window() |> start_chosen?("trigger")
    end

    test "asks how people's steps are answered only when the draft has one", ctx do
      people = "[data-testid=builder-preview-window] select[name='form[people]']"
      workflow = workflow!(ctx, two_starts([]))
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
      refute view |> try_window() |> has_element?(people)

      ask = %{
        "id" => "ask",
        "group" => "main",
        "type" => "approval",
        "name" => "Ask",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }

      draft = Map.update!(two_starts([]), "steps", &[ask | &1])
      workflow = workflow!(ctx, draft)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

      assert view |> try_window() |> has_element?(people <> " option[selected][value=first]")
      assert has_element?(view, people <> " option[value=ask]", "Ask me")
    end

    test "opens on the newest blog post, takes another one's values, and one press starts it",
         ctx do
      :ok = BlogDesk.install!()
      at = &DateTime.add(DateTime.utc_now(), &1, :day)
      old = BlogDesk.post!(ctx.site.id, %{title: "An old post", published_at: at.(-9)})
      new = BlogDesk.post!(ctx.site.id, %{title: "The newest post", published_at: at.(-1)})

      workflow = workflow!(ctx, on_a_post("{{input.post.id}}: {{input.post.title}}"))
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
      window = "[data-testid=builder-preview-window]"
      box = window <> " [name='form[input][post]']"

      assert view |> try_window() |> element(box) |> render() =~ new.id
      assert view |> element(window) |> render() |> unmarked() =~ "Blog post: id, title"
      assert has_element?(view, window, "The newest post")

      view
      |> element(window <> " form")
      |> render_change(%{
        "_target" => ["form", "record"],
        "form" => %{"record" => old.id, "input" => %{"post" => "{}"}}
      })

      assert view |> element(box) |> render() =~ old.id

      view |> form(window <> " form") |> render_submit()
      render(view)

      assert [%{sandbox: true, input: %{"post" => %{"title" => "An old post"}}}] =
               Run
               |> Ash.Query.filter(workflow_id == ^workflow.id)
               |> Ash.read!(actor: ctx.admin, tenant: ctx.site.id)
    end

    defp on_a_post(message),
      do: %{
        "triggers" => [%{"type" => "event", "settings" => %{"event" => "blog:post:published"}}],
        "groups" => [%{"key" => "main", "name" => "Main", "x" => 40, "y" => 40}],
        "steps" => [
          %{
            "id" => "say",
            "group" => "main",
            "type" => "flow.log",
            "name" => "Say",
            "settings" => %{"message" => message}
          }
        ]
      }

    # A webhook whose step reads the whole call, and a start by hand beside it.
    defp called do
      say = fn id, group, message ->
        %{
          "id" => id,
          "group" => group,
          "type" => "flow.log",
          "name" => id,
          "settings" => %{"message" => message}
        }
      end

      two_starts([])
      |> put_in(["triggers", Access.at(0)], %{
        "type" => "webhook",
        "settings" => %{"verify" => "none"}
      })
      |> Map.put("steps", [
        say.("whole", "main", "{{input}}"),
        say.("one", "back", "{{input.held.number}}")
      ])
      |> Map.put("metadata", %{
        "sample" => %{"action" => "opened", "issue" => %{"number" => 12}}
      })
    end

    defp started(ctx, workflow) do
      [run] =
        Run
        |> Ash.Query.filter(workflow_id == ^workflow.id)
        |> Ash.read!(actor: ctx.admin, tenant: ctx.site.id)

      run
    end

    test "opens on the template's whole sample, and a value added as JSON is sent as JSON", ctx do
      window = "[data-testid=builder-preview-window]"

      for {conn, admin} <- [
            {ctx.conn, ctx.admin},
            {narrow_conn(ctx.site, ["admin:dashboard:automation:*"]), ctx.admin}
          ] do
        workflow = workflow!(%{ctx | admin: admin}, called())
        {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
        try_window(view)

        assert has_element?(view, window <> " [name='form[input][issue]']")
        refute has_element?(view, window <> " [name='form[input][held]']")

        send_with = fn value ->
          view
          |> form(window <> " form")
          |> render_submit(%{
            "form" => %{
              "input" => %{
                "__extra" => %{"0" => %{"name" => "repository", "value" => value}}
              }
            }
          })
        end

        send_with.(~s({"full_name": "octo-org/site"))

        assert view |> element(window) |> render() |> unmarked() =~
                 "repository is not valid JSON: it ends too early"

        assert has_element?(view, window <> " [name='form[input][issue]']")
        send_with.(~s({"full_name": "octo-org/site"}))
        render(view)

        assert started(ctx, workflow).input == %{
                 "action" => "opened",
                 "issue" => %{"number" => 12},
                 "repository" => %{"full_name" => "octo-org/site"}
               }
      end
    end

    @form_updated [:phoenix, :live_component, :update, :stop]

    test "another start picked fills the boxes for that one and keeps why", ctx do
      workflow = workflow!(ctx, called())
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
      window = "[data-testid=builder-preview-window]"
      try_window(view)
      updated = :telemetry_test.attach_event_handlers(self(), [@form_updated])

      view
      |> form(window <> " form", %{"form" => %{"reason" => "A look", "start_key" => "trigger_2"}})
      |> render_change(%{"_target" => ["form", "start_key"]})

      assert_receive {@form_updated, ^updated, _took,
                      %{
                        component: MishkaGervaz.Form.Web.Live,
                        assigns_sockets: [{%{build_create: true}, _socket}]
                      }}

      assert start_chosen?(view, "trigger_2")
      assert has_element?(view, window <> " [name='form[input][held]']")
      refute has_element?(view, window <> " [name='form[input][issue]']")
      assert has_element?(view, window <> " input[name='form[reason]'][value='A look']")

      view |> form(window <> " form") |> render_submit()
      render(view)

      assert %{start_key: "trigger_2", input: %{"held" => %{"number" => 1}}, reason: "A look"} =
               started(ctx, workflow)

      :telemetry.detach(updated)
    end

    test "a name of the input with a default shows it as the placeholder", ctx do
      draft =
        Map.put(two_starts([]), "inputs", %{
          "fields" => [
            %{"name" => "amount", "type" => "integer", "label" => "Amount", "default" => 25}
          ]
        })

      workflow = workflow!(ctx, draft)
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))

      assert view
             |> try_window()
             |> has_element?(
               "[data-testid=builder-preview-window] input[name='form[input][amount]'][placeholder='25']"
             )
    end
  end

  test "the Preview begins its run at the start it is given", ctx do
    workflow = workflow!(ctx, two_starts([]))
    {:ok, _view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    preview_ctx = %{id: workflow.id, actor: ctx.admin}

    assert %{starts: [{"Main", "trigger"}, {"Refunds", "trigger_2"}], start_key: "trigger"} =
             Preview.defaults(session(workflow))

    assert {:ok, _started} =
             Preview.preview(:start, %{"start_key" => "trigger_2"}, %{}, preview_ctx)

    [run] = Ash.read!(Run, actor: ctx.admin, tenant: ctx.site.id)
    assert {run.start_key, run.current_step_id} == {"trigger_2", "refund"}

    drain(scheduled: true)
    run = Ash.get!(Run, run.id, actor: ctx.admin, tenant: ctx.site.id)

    heard = %Phoenix.Socket.Broadcast{event: "updated", payload: %{data: run}}
    assert {:ok, overlay, :audit} = Live.overlay(heard, %{shown?: true}, preview_ctx)
    assert overlay.steps["trigger_2"] == :done and Map.has_key?(overlay.steps, "refund")
    refute Map.has_key?(overlay.steps, "trigger") or Map.has_key?(overlay.steps, "wait")
  end

  test "where another line comes in is marked on the canvas, its chip goes to that start, and it follows a delete and an undo",
       ctx do
    workflow = workflow!(ctx, two_starts([%{"from" => "main", "to" => "back", "kind" => "meet"}]))
    {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id))
    mark = "#pb-graph-stage #pb-graph-marks-refund[data-testid=node-mark]"

    assert unmarked(view |> element(mark) |> render()) =~ "Main joins here"
    refute has_element?(view, "#pb-graph-stage #pb-graph-marks-wait")

    view |> element(mark <> "[data-mark-target=main]") |> render_click()
    assert has_element?(view, "#pb-graph-stage #pb-graph-container-main[data-selected]")
    assert_push_event(view, "pb:graph-reveal", %{selected: true})

    [edge] = session(workflow).document.edges

    {:ok, _session} =
      DocumentSession.apply_op(session(workflow).token, %{
        "kind" => "remove_edge",
        "id" => edge.id
      })

    refute has_element?(view, mark)

    render_hook(view, "shortcut", %{"key" => "undo"})
    assert has_element?(view, mark)
  end

  test "a step's run dot shows only while a run is drawn over the canvas" do
    node = %MishkaCmsBuilder.Graph.Node{id: "wait", type: "delay", label: "Wait", data: %{}}
    ran = %{shown?: true, run: %{id: "r"}, steps: %{}}

    refute render_component(&MishkaAutomationWeb.Builder.Nodes.step/1, node: node) =~ "step-dot"

    assert render_component(&MishkaAutomationWeb.Builder.Nodes.step/1, node: node, overlay: ran) =~
             ~s(data-state="not_reached")

    refute render_component(&MishkaAutomationWeb.Builder.Nodes.step/1,
             node: node,
             overlay: %{ran | shown?: false}
           ) =~ "step-dot"
  end
end
