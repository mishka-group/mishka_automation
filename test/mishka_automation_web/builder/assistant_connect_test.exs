# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.AssistantConnectTest do
  @moduledoc """
  The workflow builder's Assistant tab says where an agent connects (#204): under one closed
  "Connect an agent" row, a chip per agent, each with its whole setup for the `dev` MCP on the
  workflow's own site, then that address, for the site's admin and for a master who opened another
  site's workflow.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Hub.Connect
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Install.Extensions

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

  setup do
    store =
      create_site!(host: "store#{System.unique_integer([:positive])}.test", active: true)

    cache_site(store)
    :ok = Extensions.mark_installed!(store.id, :mishka_automation, "0.0.1")
    owner = create_admin("store-owner@example.com", store.id)
    project = create_project!(%{name: "Ops"}, actor: owner, tenant: store.id)

    workflow =
      create_workflow!(%{name: "Translate broken links", project_id: project.id, draft: @draft},
        actor: owner,
        tenant: store.id
      )

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{store: store, owner: owner, workflow: workflow}
  end

  defp assistant(conn, workflow) do
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id))
    render_click(view, "set_rail_tab", %{"tab" => "assistant"})
    view
  end

  defp connect_text(view) do
    view
    |> element("#pb-agents-connect")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  defp assert_dev_lines(view, store) do
    text = connect_text(view)
    address = ~r{https?://#{Regex.escape(store.host)}(:\d+)?/mcp/dev}

    assert has_element?(view, ~s(#pb-agents-more[aria-expanded="false"]))
    assert has_element?(view, "#pb-agents-details[inert] #pb-agents-connect")
    assert text =~ "MCP address"
    assert text =~ address
    refute text =~ "/mcp/content"

    [shown | _port] = Regex.run(address, text)

    setup = %{
      address: shown,
      name: Connect.client_name(store.id, "dev"),
      way: :browser,
      registration?: false
    }

    for {agent, index} <- Enum.with_index(Connect.agents()) do
      chip = ~s([data-role=pb-connect-chip][id$="-chip-#{agent.key}"])
      assert has_element?(view, chip <> ~s([aria-checked="#{index == 0}"]))

      for %{text: line} = block <- Connect.lines(agent, setup), !block[:note] do
        assert view
               |> element(~s([data-choice="#{agent.key}"]))
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-role=pb-connect-text]")
               |> Enum.any?(&(LazyHTML.text(&1) == line))
      end
    end
  end

  test "the site's admin reads the dev MCP of its site and each agent's line, off or on",
       %{store: store, owner: owner, workflow: workflow} do
    view = store.host |> build_conn_for_host() |> log_in(owner) |> assistant(workflow)
    assert_dev_lines(view, store)

    view |> element("#pb-agents-switch") |> render_click()
    assert has_element?(view, ~s(#pb-agents-switch[aria-checked="true"]))
    assert_dev_lines(view, store)
  end

  test "a master on another site's workflow reads that site's dev MCP, and the switch is that site's",
       %{conn: conn, store: store, workflow: workflow} do
    master = create_admin("master@example.com")
    view = conn |> log_in(master) |> assistant(workflow)
    assert_dev_lines(view, store)

    view |> element("#pb-agents-switch") |> render_click()
    assert has_element?(view, ~s(#pb-agents-switch[aria-checked="true"]))
    assert_dev_lines(view, store)

    assert %{site_id: site_id} =
             MishkaCmsBuilder.AgentAccess.on(
               {:kind, MishkaAutomationWeb.Builder.WorkflowKind.key()},
               workflow.id,
               store.id
             )

    assert site_id == store.id
  end
end
