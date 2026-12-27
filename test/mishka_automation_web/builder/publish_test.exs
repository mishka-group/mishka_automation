# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.PublishTest do
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Builder.{Publishing, PublishNote, RollBack}
  alias MishkaAutomation.Resources.Calculations.VersionChanges
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Workflow
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Builder.{Document, FormWindow}

  @draft %{
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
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

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    workflow =
      create_workflow!(%{name: "Wait", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    %{workflow: workflow}
  end

  # The draft's one open to-do item is a first try in the sandbox.
  defp tried(ctx) do
    start_run!(%{workflow_id: ctx.workflow.id, sandbox: true},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    ctx
  end

  defp make(resource, action, params, actor) do
    resource
    |> Ash.Changeset.for_create(action, params, actor: actor)
    |> Ash.create(actor: actor)
  end

  test "the stage asks what changed: needed, at most 160 characters, and nothing is written",
       ctx do
    assert {:error, _} = make(PublishNote, :ask, %{note: ""}, ctx.admin)
    assert {:error, _} = make(PublishNote, :ask, %{note: String.duplicate("a", 161)}, ctx.admin)
    assert {:ok, %{note: "First"}} = make(PublishNote, :ask, %{note: " First "}, ctx.admin)

    workflow = Ash.get!(Workflow, ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
    assert is_nil(workflow.live_version_id)
  end

  test "rolling back asks why and publishes the old version again as a new one", ctx do
    tried(ctx)
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    {:ok, workflow} = MishkaAutomation.go_live(ctx.workflow, %{note: "One"}, opts)
    {:ok, _workflow} = MishkaAutomation.go_live(workflow, %{note: "Two"}, opts)

    [_two, one] =
      MishkaAutomation.list_versions!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)

    assert {:error, _} =
             make(
               RollBack,
               :roll_back,
               %{workflow_id: ctx.workflow.id, version_id: one.id},
               ctx.admin
             )

    assert {:ok, %{number: 3, draft: draft}} =
             make(
               RollBack,
               :roll_back,
               %{workflow_id: ctx.workflow.id, version_id: one.id, reason: "Two broke it"},
               ctx.admin
             )

    assert [%{"id" => "wait"}] = draft["steps"]
  end

  test "the publish window says what a publish does and whether a run is in flight", ctx do
    html = publish_window(ctx)
    assert unmarked(html) =~ "Publish v1"
    assert unmarked(html) =~ "No run is in flight. New runs use v1 at once."
    assert unmarked(html) =~ "never edited after it is published"

    tried(ctx)

    {:ok, _live} =
      MishkaAutomation.go_live(ctx.workflow, %{note: "One"},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    start_run!(%{workflow_id: ctx.workflow.id},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    Workflow
    |> Ash.get!(ctx.workflow.id, actor: ctx.admin, tenant: ctx.site.id)
    |> MishkaAutomation.save_draft!(
      put_in(@draft, ["steps", Access.at(0), "name"], "Wait longer"),
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    assert unmarked(publish_window(ctx)) =~
             "One run is in flight. It finishes on v1. New runs use v2."

    MishkaAutomation.update_workflow_settings!(ctx.workflow, %{max_parallel_runs: 1},
      actor: ctx.admin,
      tenant: ctx.site.id
    )

    waits = start_run!(%{workflow_id: ctx.workflow.id}, actor: ctx.admin, tenant: ctx.site.id)
    assert waits.state == :held

    assert unmarked(publish_window(ctx)) =~
             "2 runs are in flight. They finish on v1. New runs use v2."
  end

  test "the in-flight line counts the runs that finish on the live version" do
    assert unmarked(FormWindow.Publish.flight(0, %{live: nil, next: 1})) =~
             "New runs use v1 at once"

    assert unmarked(FormWindow.Publish.flight(3, %{live: 2, next: 3})) ==
             "3 runs are in flight. They finish on v2. New runs use v3."
  end

  test "what does not fit scrolls between the head and the buttons, which always show", ctx do
    window = ctx |> publish_window() |> LazyHTML.from_fragment()
    frame = LazyHTML.query(window, "#publish-frame")
    assert [size] = LazyHTML.attribute(frame, "class")
    assert size =~ "max-h-[calc(100dvh-64px)]", "never taller than the screen"
    assert size =~ "max-[680px]:h-dvh", "the whole screen of a phone"

    scrolls = "#publish-frame > .overflow-y-auto"
    count = &(window |> LazyHTML.query(&1) |> Enum.count())
    assert count.(scrolls <> " [data-testid=publish-changes]") == 1

    for button <- ~w(builder-window-cancel builder-window-save) do
      assert count.("#publish-frame [data-testid=#{button}]") == 1
      assert count.(scrolls <> " [data-testid=#{button}]") == 0
    end
  end

  describe "what the publish window shows before it publishes" do
    test "a first publish lists every step as new", ctx do
      html = publish_window(ctx)

      assert unmarked(html) =~ "Nothing is live yet"
      assert unmarked(html) =~ "Adds 1 step: Wait"
    end

    test "after a publish it lists what changed since the live version, by name", ctx do
      tried(ctx)
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, workflow} = MishkaAutomation.go_live(ctx.workflow, %{note: "One"}, opts)

      [wait] = @draft["steps"]

      draft = %{
        @draft
        | "steps" => [
            put_in(wait, ["settings", "seconds"], 3),
            %{wait | "id" => "rest", "name" => "Rest"}
          ]
      }

      {:ok, _workflow} = MishkaAutomation.save_draft(workflow, draft, opts)

      html = publish_window(ctx)
      assert unmarked(html) =~ "Since v1"
      assert unmarked(html) =~ "Adds 1 step: Rest"
      assert unmarked(html) =~ "Changes 1 step: Wait"
      refute unmarked(html) =~ "Removes"
    end

    test "with nothing changed since the live version it says so", ctx do
      tried(ctx)

      {:ok, _live} =
        MishkaAutomation.go_live(ctx.workflow, %{note: "One"},
          actor: ctx.admin,
          tenant: ctx.site.id
        )

      html = publish_window(ctx)
      assert unmarked(html) =~ "The draft is the same as v1: there is nothing to publish."
      assert unmarked(html) =~ "v1 is live"
      refute unmarked(html) =~ "Publish v2"
      refute html =~ "builder-window-save"
      refute html =~ "publish-check"

      assert {:error, said} =
               MishkaAutomation.Builder.Publishing.publish(%{}, %{"note" => "Again"}, %{
                 id: ctx.workflow.id,
                 actor: ctx.admin
               })

      assert unmarked(said) =~ "there is nothing to publish"

      assert [%{number: 1}] =
               MishkaAutomation.list_versions!(ctx.workflow.id,
                 actor: ctx.admin,
                 tenant: ctx.site.id
               )
    end

    test "says that a note its steps keep waits for a person, as a tip and no warning", ctx do
      {:ok, _made} = MishkaAutomation.Knowledge.ensure_memories(ctx.site.id)

      keep = %{
        "id" => "keep",
        "group" => "main",
        "type" => "knowledge.save",
        "name" => "Keep",
        "settings" => %{"title" => "A note", "text" => "Its text."}
      }

      html = publish_window(ctx, Map.update!(@draft, "steps", &(&1 ++ [keep])))
      page = LazyHTML.from_fragment(html)
      assert [_one] = page |> LazyHTML.query("[data-testid=publish-tip]") |> Enum.to_list()
      assert unmarked(html) =~ "waits for a person first."
      refute html =~ ~s(data-testid="publish-warning")
    end

    test "what a publish waits for stands apart from the Audit's warnings, with a way to do it",
         ctx do
      html = publish_window(ctx, @draft)
      refute html =~ ~s(data-testid="publish-warning")
      assert unmarked(html) =~ "Never tried in the sandbox"
      assert unmarked(html) =~ "A publish waits for one run in the sandbox"
      assert unmarked(html) =~ "Not yet. Never tried in the sandbox."

      [button] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=publish-wait-fix]")
        |> LazyHTML.attributes()

      assert {"phx-click", "audit_fix"} in button
      assert {"phx-value-rule", "sandbox"} in button and {"phx-value-fix", "try"} in button

      tried(ctx)
      refute publish_window(ctx, @draft) =~ ~s(data-testid="publish-waits")
    end

    test "a refused press says why in the window", ctx do
      {:error, reason} =
        Publishing.publish(%{}, %{"note" => "x"}, %{id: ctx.workflow.id, actor: ctx.admin})

      html = publish_window(ctx, @draft, %{refused: reason})

      said =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-testid=publish-refused][role=alert]")
        |> LazyHTML.text()

      assert unmarked(said) =~ "Not published yet. This comes first:"
      refute unmarked(html) =~ "Fix 1 thing first"
      assert unmarked(html) =~ "Never tried in the sandbox"
    end

    test "with the sandbox try and a tool on Never open, both are named, each once", ctx do
      tool = "knowledge.save"
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(tool), :never)
      opts = [actor: ctx.admin, tenant: ctx.site.id]
      {:ok, workflow} = MishkaAutomation.save_draft(ctx.workflow, saves(tool), opts)

      press = fn ->
        Publishing.publish(%{}, %{"note" => "x"}, %{id: workflow.id, actor: ctx.admin})
      end

      # In what the publish waits for; the foot says again which one is first.
      once? = fn html ->
        waits = html |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=publish-waits]")

        waits |> LazyHTML.text() |> String.split("Its tool knowledge.save is set to") |> length() ==
          2
      end

      {:error, reason} = press.()
      html = ctx |> publish_window(saves(tool), %{refused: reason}) |> unmarked()

      assert html =~ "One more thing above waits too."
      assert html =~ "Not published yet. These 2 things come first:"
      assert html =~ "Never tried in the sandbox"
      assert once?.(html)
      assert html =~ "Not yet. Its tool knowledge.save is set to Never"

      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(tool), :ask)
      tried(ctx)
      {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(tool), :never)
      {:error, reason} = press.()
      html = ctx |> publish_window(saves(tool), %{refused: reason}) |> unmarked()

      assert html =~ "Not published yet. This comes first:"
      assert once?.(html)
      assert html =~ "Not yet. Its tool knowledge.save is set to Never"
    end

    test "a refusal the list does not hold keeps its own words", ctx do
      html = publish_window(ctx, @draft, %{refused: "Another person published v2 meanwhile."})
      assert html =~ "Another person published v2 meanwhile."
    end
  end

  test "the named changes between two definitions leave made steps and drawing out" do
    before = %{
      "steps" => [
        %{"id" => "a", "name" => "A", "type" => "delay", "settings" => %{"seconds" => 1}},
        %{"id" => "b", "name" => "B", "type" => "delay", "position" => %{"x" => 1}},
        %{"id" => "main__join", "name" => "Made", "type" => "join"}
      ],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0}],
      "pipes" => [%{"from" => "main", "to" => "next"}],
      "limits" => %{}
    }

    now = %{
      "steps" => [
        %{"id" => "a", "name" => "A", "type" => "delay", "settings" => %{"seconds" => 2}},
        %{"id" => "b", "name" => "B", "type" => "delay", "position" => %{"x" => 9}},
        %{"id" => "c", "name" => "C", "type" => "delay"}
      ],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 500}],
      "pipes" => [%{"from" => "main", "to" => "next", "route" => %{"bend" => 4}}],
      "limits" => %{"max_run_seconds" => 60}
    }

    assert VersionChanges.named(before, now) == [
             %{kind: :steps_added, names: ["C"]},
             %{kind: :steps_changed, names: ["A"]},
             %{kind: :settings_changed, names: []}
           ]

    assert VersionChanges.named(before, before) == []
    assert [%{kind: :steps_added, names: ["A", "B"]}] = VersionChanges.named(nil, before)
  end

  defp saves(tool) do
    step = %{
      "id" => "save",
      "group" => "main",
      "type" => "cms.tool_call",
      "name" => "Save it",
      "settings" => %{"tool" => tool, "args" => %{"title" => "Hours", "text" => "Nine to five"}}
    }

    Map.merge(@draft, %{"steps" => [step], "meta" => %{"name" => "Wait"}})
  end

  defp publish_window(ctx, draft \\ nil, params \\ %{}) do
    render_component(FormWindow.Publish,
      id: "publish",
      params: params,
      session: session(ctx, draft),
      current_user: ctx.admin
    )
  end

  defp session(ctx, nil), do: %{resource_id: ctx.workflow.id}

  defp session(ctx, draft) do
    {:ok, graph} = draft |> Document.to_graph() |> MishkaCmsBuilder.Graph.builder()

    %{
      resource_id: ctx.workflow.id,
      document: graph,
      document_module: MishkaCmsBuilder.Graph,
      token: nil
    }
  end
end
