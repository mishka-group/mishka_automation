# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.LiveTest do
  use MishkaAutomation.DataCase, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Run
  alias MishkaAutomationWeb.Builder.Live

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    %{site: site, admin: admin, ctx: %{id: Ash.UUID.generate(), actor: admin, site_id: site.id}}
  end

  test "a site user follows its own site's runs, a master every site's", %{site: site} do
    assert Live.topics(%{site_id: site.id}) == [
             "automation:run:#{site.id}:created",
             "automation:run:#{site.id}:updated"
           ]

    assert Live.topics(%{site_id: nil}) == ["automation:run:created", "automation:run:updated"]
  end

  test "a run of this workflow is drawn, another workflow's is ignored", %{ctx: ctx, site: site} do
    run = %Run{
      id: Ash.UUID.generate(),
      workflow_id: ctx.id,
      site_id: site.id,
      state: :running,
      current_step_id: "fetch",
      definition: %{"steps" => [%{"id" => "fetch", "name" => "Fetch the page"}]}
    }

    heard = %Phoenix.Socket.Broadcast{event: "updated", payload: %{data: run}}

    assert {:ok, %{run: %{state: :running, step_name: "Fetch the page"}, steps: %{}} = overlay} =
             Live.overlay(heard, %{shown?: true}, ctx)

    assert Live.link_label(%{overlay: overlay}) =~ ~s(Live: running "Fetch the page")

    other = %{heard | payload: %{data: %{run | workflow_id: Ash.UUID.generate()}}}
    assert :ignore = Live.overlay(other, overlay, ctx)
  end

  test "a run waiting for its time says so; only a person's step waits for a person",
       %{ctx: ctx, site: site} do
    run = %Run{
      id: Ash.UUID.generate(),
      workflow_id: ctx.id,
      site_id: site.id,
      state: :waiting,
      current_step_id: "pause",
      definition: %{"steps" => [%{"id" => "pause", "name" => "Pause a while"}]}
    }

    heard = %Phoenix.Socket.Broadcast{event: "updated", payload: %{data: run}}

    assert {:ok, %{run: %{waits_for: :time}} = overlay} =
             Live.overlay(heard, %{shown?: true}, ctx)

    label = Live.link_label(%{overlay: overlay})
    assert label =~ ~s(waits at "Pause a while")
    refute label =~ "person"

    asking = put_in(overlay, [:run, :waits_for], :person)
    assert Live.link_label(%{overlay: asking}) =~ ~s(waits for a person at "Pause a while")
  end

  test "the workflow kind draws its pipes from the header line, with the design's corners" do
    opts = MishkaCmsBuilder.Graph.Scene.options(MishkaAutomationWeb.Builder.WorkflowKind)

    assert opts[:ports][:anchor] == :header
    assert Enum.sort(opts[:ports][:sides]) == [:bottom, :left, :right, :top]
    assert opts[:edge][:corner] == 2
  end

  test "the run log of a workflow that never ran leads to the sandbox, on the workflow's page" do
    html =
      render_component(MishkaAutomationWeb.Builder.RunLog,
        id: "run-log",
        overlay: %{shown?: true, run: nil},
        session: %{resource_id: "wf-1"}
      )

    link = html |> LazyHTML.from_fragment() |> LazyHTML.query("[data-testid=run-log-try]")

    assert LazyHTML.attribute(link, "href") == ["/admin/dashboard/automation/workflows/wf-1"]
    assert LazyHTML.text(link) =~ "Try it"
  end

  test "a workflow that never ran opens with no run", %{ctx: ctx} do
    assert {:ok, %{run: nil, steps: %{}}} = Live.overlay(:opened, %{shown?: true}, ctx)
    assert Live.link_label(%{overlay: %{run: nil}}) =~ "No run yet"
    assert Live.toggle_label(%{overlay: %{shown?: false}}) == "Show the latest run"
  end
end
