# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.DarkModeTest do
  @moduledoc """
  The workflow builder's parts draw with the builder's colour tokens only, so the builder's page
  puts no dark-mode filter island around them (`chrome` `dark :tokens` of
  `MishkaAutomationWeb.Builder.WorkflowKind`): its footer, its own rail tabs, its windows and its
  graph stage. Only a gervaz form in them, which draws with colours of its own, stands on one
  (`MishkaAutomationWeb.Builder.Parts.form_ground/1`).
  """
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin
  import Phoenix.LiveViewTest

  alias MishkaAutomationWeb.Builder.WorkflowKind
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Builder.Kind.Info
  alias MishkaCmsCore.Install.Extensions

  @draft %{
    "meta" => %{"name" => "Weekly digest", "description" => "Sends the weekly digest."},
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

  setup :serve_localhost!

  setup %{site: site} do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Content"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{project_id: project.id, draft: @draft}, actor: admin, tenant: site.id)

    %{workflow: workflow}
  end

  defp page(conn, workflow) do
    {:ok, view, _html} = live(conn, "/admin/dashboard/automation/workflows/#{workflow.id}/edit")
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query(selector)

  defp island?(view, selector),
    do: query(view, "#{selector}[data-pb-island], [data-pb-island] #{selector}") |> Enum.any?()

  # A form's own ground is the one that is.
  defp filter?(view, selector),
    do:
      view
      |> query("#{selector}, #{selector} *:not([data-role=automation-form-ground])")
      |> LazyHTML.attribute("class")
      |> Enum.any?(&String.contains?(&1, "filter:invert"))

  test "no island around the stage, the foot, the Inspector's tab or the library", ctx do
    view = page(ctx.conn, ctx.workflow)

    assert_free(view, ["#pb-graph-stage", "#pb-kind-footer", "#pb-kind-library-body"])

    render_click(view, "set_left_tab", %{"tab" => "inspector"})
    assert_free(view, ["#pb-kind-inspector-body"])
    ground = "#pb-kind-inspector-body [data-role=automation-form-ground][data-pb-island]"
    assert view |> query(ground <> " label") |> Enum.any?()
  end

  # A form off its ground draws its light labels and white boxes on the dark rail.
  test "every form of the Inspector stands on its ground: a step of a model or an agent, a start and a group",
       %{site: site} = ctx do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")

    steps =
      for {id, type, settings} <- [
            {"ask", "ai.agent", %{"prompt" => "Tidy the drafts"}},
            {"write", "ai.generate", %{"prompt" => "Greet Ana.", "work" => "mine"}},
            {"code", "agent.session", %{"task" => "Fix it"}}
          ],
          do: %{
            "id" => id,
            "group" => "main",
            "type" => type,
            "name" => id,
            "settings" => settings
          }

    draft = %{
      @draft
      | "steps" => steps,
        "triggers" => [
          %{"type" => "event", "settings" => %{"event" => "cms_core:media:any_create"}}
        ]
    }

    {:ok, workflow} =
      MishkaAutomation.save_draft(ctx.workflow, draft, authorize?: false, tenant: site.id)

    for at <- [[step: "ask"], [step: "write"], [step: "code"], [step: "trigger"], [group: "main"]] do
      {:ok, view, _html} = live(ctx.conn, Routes.builder_path(workflow.id, at))
      render_async(view)
      assert_grounded(view, at)

      for chip <- chips(view) do
        view |> element("#" <> chip) |> render_click()
        render_async(view)
        assert_grounded(view, chip)
      end
    end
  end

  defp chips(view),
    do: view |> query("#pb-kind-inspector-body [id^=step-chip-]") |> LazyHTML.attribute("id")

  defp assert_grounded(view, at) do
    forms = "form[phx-change=validate]"
    ground = "[data-role=automation-form-ground][data-pb-island] "
    ids = &(view |> query("#pb-kind-inspector-body " <> &1) |> LazyHTML.attribute("id"))
    assert {at, ids.(forms)} == {at, ids.(ground <> forms)}
  end

  defp assert_free(view, selectors) do
    for selector <- selectors do
      assert has_element?(view, selector), selector
      refute island?(view, selector), "#{selector} has an island"
      refute filter?(view, selector), "#{selector} is filtered"
    end
  end

  test "the parts carry token classes and no typed colour", ctx do
    view = page(ctx.conn, ctx.workflow)
    foot = view |> query("#pb-kind-footer") |> LazyHTML.to_html()
    stage = view |> query("#pb-graph-stage") |> LazyHTML.to_html()

    assert foot =~ "bg-(--pb-work)"
    assert stage =~ "text-(--pb-ink)"

    for html <- [foot, stage] do
      refute html =~ ~r/-\[#[0-9a-fA-F]{3,8}\]/
      refute html =~ ~r/(?:bg|text)-white/
    end
  end

  test "a window the toolbar opens has no island either", ctx do
    view = page(ctx.conn, ctx.workflow)

    view |> element("#pb-kind-tool-add_pipe") |> render_click()

    assert has_element?(view, "#pb-kind-window-box")
    refute island?(view, "#pb-kind-window-box")
    refute filter?(view, "#pb-kind-window-box")
    ground = "#pb-kind-window-box [data-role=automation-form-ground][data-pb-island]"
    assert has_element?(view, ground <> " form")
    assert view |> query("#pb-kind-window-box") |> LazyHTML.to_html() =~ "bg-(--pb-float)"
  end

  test "the builder's own Audit keeps its island", ctx do
    view = page(ctx.conn, ctx.workflow)

    render_click(view, "set_rail_tab", %{"tab" => "audit"})

    assert view |> query("#pb-kind-rail [data-pb-island]") |> Enum.any?()
  end

  describe "the toolbar's priorities" do
    test "reach the bar's buttons: 1 stays, 2 and 3 leave for the ••• menu, 3 first", ctx do
      view = page(ctx.conn, ctx.workflow)

      priority = fn key ->
        view |> query("#pb-kind-tool-#{key}") |> LazyHTML.attribute("data-priority")
      end

      assert priority.("add_group") == []
      assert priority.("add_pipe") == []
      assert priority.("latest_run") == []
      assert priority.("add_loop") == ["2"]
      assert priority.("tidy") == ["3"]
    end

    test "are the kind's, 1 to 3" do
      priorities = Map.new(Info.toolbar(WorkflowKind), &{&1.name, &1.priority})

      assert priorities == %{add_group: 1, add_pipe: 1, add_loop: 2, tidy: 3, latest_run: 1}
    end
  end

  describe "the kind" do
    test "goes dark by the tokens and draws its edges with them" do
      assert Info.chrome_dark!(WorkflowKind) == :tokens

      for {_tone, colours} <- Info.edge_tones(WorkflowKind), {_part, colour} <- colours do
        assert colour =~ ~r/^var\(--pb-[a-z0-9-]+\)$/
      end
    end

    # It reads the builder's own source files, which VacuousTest cannot see as application code.
    # credo:disable-for-next-line Jump.CredoChecks.VacuousTest
    test "types no colour in its parts: classes read tokens, a library tile too" do
      files = Path.wildcard("lib/mishka_automation_web/builder/*.ex")
      assert length(files) > 20

      for file <- files,
          {line, number} <- file |> File.read!() |> String.split("\n") |> Enum.with_index(1),
          not String.starts_with?(String.trim_leading(line), "#"),
          typed <-
            Regex.scan(~r/#[0-9a-fA-F]{6}\b|(?:bg|text|border)-white\b/, line) do
        flunk("#{file}:#{number} types #{hd(typed)}; read a token (`--pb-*`) instead")
      end
    end
  end
end
