# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.HubOpenToAgentsTest do
  @moduledoc """
  The MCP hub's "Open to agents" section, which the builder adds on `"dashboard:page_parts"`
  (ADR 0031), with the workflows Automation names on `"builder:agent:documents"`
  (`MishkaAutomation.Hooks.BuilderAgentDocuments`): a master sees every site's switches with the
  site named (and a master with one site picked, that site's), a site admin who opens an editor sees its own site's only, a person who opens no
  editor sees no section, the picker offers a person only the workflows they may open, and a
  switch turned on or off shows on the hub at once.
  """
  use MishkaAutomation.Test.HubPageCase

  alias MishkaAutomation.Hooks.BuilderAgentDocuments
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.{AgentAccess, OpenToAgents}
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Test.Factory

  @editor MishkaAutomation.Test.HubPageCase.admin_permissions() ++
            ["admin:dashboard:automation:workflow", "admin:dashboard:runtime:page"]

  @kind {:kind, "automation.workflow"}

  setup %{site: site} do
    editor = Factory.create_user_with_permissions!(@editor, site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: editor, tenant: site.id)

    workflow =
      create_workflow!(%{name: "Translate broken links", project_id: project.id},
        actor: editor,
        tenant: site.id
      )

    other = create_site!(host: "other#{System.unique_integer([:positive])}.test", active: true)
    cache_site(other)
    :ok = MishkaCmsCore.Install.Extensions.mark_installed!(other.id, :mishka_automation, "0.0.1")
    stranger = Factory.create_user_with_permissions!(@editor, site_id: other.id)
    far = create_project!(%{name: "Far"}, actor: stranger, tenant: other.id)

    far_workflow =
      create_workflow!(%{name: "Another site's flow", project_id: far.id},
        actor: stranger,
        tenant: other.id
      )

    %{
      editor: editor,
      editor_conn: log_in(build_conn_for_host(), editor),
      workflow: workflow,
      other: other,
      stranger: stranger,
      far_workflow: far_workflow
    }
  end

  defp section_text(view) do
    view
    |> element("#open-to-agents")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.replace(~r/\s+/, " ")
  end

  test "a master on All sites sees every site's workflow open to agents, named, with its site and its builder",
       %{master: master, master_conn: conn, workflow: workflow, far_workflow: far} = ctx do
    {:ok, _on} = AgentAccess.turn_on(@kind, workflow, ctx.editor)
    {:ok, _on} = AgentAccess.turn_on(@kind, far, ctx.stranger)

    {:ok, picked, _html} = open_hub(conn)
    assert section_text(picked) =~ workflow.name
    refute section_text(picked) =~ far.name

    :ok = AdminSite.keep(master, AdminSite.all())
    {:ok, view, _html} = open_hub(conn)
    text = section_text(view)

    assert text =~ "Open to agents"
    assert text =~ workflow.name and text =~ far.name
    assert text =~ "Workflow"
    assert text =~ ctx.other.name
    assert has_element?(view, ~s(#open-to-agents a[href="#{Routes.builder_path(workflow.id)}"]))
    assert {@kind, "Workflow"} in OpenToAgents.targets(master)
  end

  test "a site admin who opens an editor sees its own site's workflow, never another site's", %{
    editor_conn: conn,
    editor: editor,
    workflow: workflow,
    far_workflow: far,
    stranger: stranger
  } do
    {:ok, _on} = AgentAccess.turn_on(@kind, workflow, editor)
    {:ok, _on} = AgentAccess.turn_on(@kind, far, stranger)

    {:ok, view, _html} = open_hub(conn)
    text = section_text(view)

    assert text =~ workflow.name
    refute text =~ far.name
  end

  test "a person who opens no editor gets no section", %{site_admin_conn: conn} do
    {:ok, view, _html} = open_hub(conn)

    refute has_element?(view, "#open-to-agents")
  end

  test "the picker offers a site admin its own site's workflows and a master every site's", %{
    editor: editor,
    master: master,
    workflow: workflow,
    far_workflow: far
  } do
    own = @kind |> OpenToAgents.candidates(editor) |> Enum.map(& &1.id)
    assert workflow.id in own
    refute far.id in own

    every = @kind |> OpenToAgents.candidates(master) |> Enum.map(& &1.id)
    assert workflow.id in every and far.id in every

    assert {:halt, _sentence} =
             OpenToAgents.form_params(
               %{"form" => %{"target" => "kind:automation.workflow", "document_id" => far.id}},
               %{current_user: editor}
             )

    assert {:error, _refused} = AgentAccess.turn_on(@kind, far, editor)
    refute AgentAccess.on(@kind, far.id, far.site_id)
  end

  test "a switch turned on shows on the hub at once, and Turn off there turns the builder's off",
       %{
         editor_conn: conn,
         editor: editor,
         workflow: workflow
       } do
    {:ok, view, _html} = open_hub(conn)
    refute section_text(view) =~ workflow.name

    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, AgentAccess.topic(workflow.id))
    {:ok, _on} = AgentAccess.turn_on(@kind, workflow, editor)
    assert_receive %Phoenix.Socket.Broadcast{topic: "builder_agent_access:" <> _on}

    render_async(view)
    assert section_text(view) =~ workflow.name

    {:ok, builder, _html} = live(conn, Routes.builder_path(workflow.id))
    render_click(builder, "set_rail_tab", %{"tab" => "assistant"})
    assert has_element?(builder, ~s(#pb-agents-switch[aria-checked="true"]))

    view
    |> element(~s(#open-to-agents-table [phx-value-action="turn_off"]))
    |> render_click()

    assert_receive %Phoenix.Socket.Broadcast{topic: "builder_agent_access:" <> _off}
    refute AgentAccess.on(@kind, workflow.id, workflow.site_id)
    assert has_element?(builder, ~s(#pb-agents-switch[aria-checked="false"]))
  end

  test "an archived workflow keeps its name, says it is archived and is not offered; a deleted one takes its switch along",
       %{editor: editor, editor_conn: conn, workflow: workflow} do
    {:ok, _on} = AgentAccess.turn_on(@kind, workflow, editor)
    MishkaAutomation.archive_workflow!(workflow, %{}, actor: editor, tenant: workflow.site_id)

    ask = %{kind: "automation.workflow", actor: editor, ids: [workflow.id], search: nil}
    name = workflow.name

    assert [%{name: ^name, archived: true}] = BuilderAgentDocuments.workflows(ask)
    assert [%{archived: true}] = BuilderAgentDocuments.workflows(%{ask | ids: nil, search: name})
    refute workflow.id in Enum.map(OpenToAgents.candidates(@kind, editor), & &1.id)

    {:ok, view, _html} = open_hub(conn)
    assert section_text(view) =~ name

    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, AgentAccess.topic(workflow.id))
    Ash.destroy!(workflow, action: :master_destroy, authorize?: false)

    assert_received %Phoenix.Socket.Broadcast{topic: "builder_agent_access:" <> _off}
    refute AgentAccess.on(@kind, workflow.id, workflow.site_id)

    render_async(view)
    refute section_text(view) =~ name
  end
end
