# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Connection.MissingTest do
  @moduledoc """
  A step that names a connection its site does not have (#10): the Audit says it on the step, and a
  publish, or an old version published again, is refused with the step's name.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Connection.Missing
  alias MishkaAutomationWeb.Builder.{Audit, ConnectWindow, Document}
  alias MishkaCmsBuilder.Graph

  @sentence ~s(The connection "Help desk" is not connected yet.)

  setup :automation_site

  setup ctx do
    %{opts: [actor: ctx.admin, tenant: ctx.site.id]}
  end

  defp draft(connection \\ "Help desk") do
    settings = %{"url" => "/tickets", "connection" => connection}
    call = %{"id" => "call", "group" => "main", "type" => "http", "name" => "Ask the desk"}
    log = %{"id" => "log", "group" => "main", "type" => "flow.log", "name" => "Say it"}

    %{
      "meta" => %{"name" => "Tickets"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        Map.put(call, "settings", settings),
        Map.put(log, "settings", %{"message" => "Done"})
      ]
    }
  end

  defp connection!(ctx, name, opts \\ nil) do
    MishkaAutomation.create_connection!(
      %{
        name: name,
        kind: "api_key",
        base_url: "https://desk.example.com",
        secret: "the-desk-secret-value"
      },
      opts || ctx.opts
    )
  end

  defp workflow!(ctx),
    do: create_workflow!(%{project_id: ctx.project.id, draft: draft()}, ctx.opts)

  defp said({:error, %{errors: errors}}), do: Enum.map(errors, &unmarked(Exception.message(&1)))

  defp findings(ctx) do
    {:ok, graph} = draft() |> Document.to_graph() |> Graph.builder()

    graph
    |> Graph.dump()
    |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id, id: nil})
    |> Enum.filter(&(&1.rule == "no_connection"))
  end

  test "a publish is refused and names the step, until the site has the connection", ctx do
    workflow = workflow!(ctx)
    assert [said] = workflow |> MishkaAutomation.publish_workflow(ctx.opts) |> said()
    assert said =~ "Step Ask the desk: " <> @sentence
    assert MishkaAutomation.get_workflow!(workflow.id, ctx.opts).state == :draft

    # The same name on another site is not this site's.
    other = create_site!(name: "shop")

    theirs =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)

    connection!(ctx, "Help desk", actor: theirs, tenant: other.id)
    assert {:error, _refused} = MishkaAutomation.publish_workflow(workflow, ctx.opts)

    connection!(ctx, "help DESK")
    assert MishkaAutomation.publish_workflow!(workflow, ctx.opts).state == :active
  end

  test "an old version is not published again once its connection is gone", ctx do
    connection = connection!(ctx, "Help desk")
    workflow = MishkaAutomation.publish_workflow!(workflow!(ctx), ctx.opts)
    Ash.destroy!(connection, ctx.opts)

    assert [said] =
             workflow
             |> MishkaAutomation.restore_workflow(workflow.live_version_id, ctx.opts)
             |> said()

    assert said =~ @sentence
  end

  test "the Audit says it on the step and holds a publish, with no error to stop a try", ctx do
    assert [%{level: :warning, holds: true, node: "call", message: message}] = findings(ctx)
    assert unmarked(message) == @sentence

    connection!(ctx, "Help desk")
    assert findings(ctx) == []
  end

  test "the Audit's Connect it opens the connection window, for who may make one", ctx do
    {:ok, graph} = draft() |> Document.to_graph() |> Graph.builder()
    document = Graph.dump(graph)

    press = fn actor ->
      viewer = %{actor: actor, site_id: ctx.site.id, id: nil}
      Audit.fix("no_connection", "connect", [{:node, "call"}], document, viewer)
    end

    assert [%{fixes: [%{fix: "connect", label: "Connect it"}]}] = findings(ctx)
    assert {:window, ConnectWindow} = press.(ctx.admin)

    editor =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert {:error, why} = press.(editor)
    assert why =~ "Only a person who may change this site's settings"
  end

  test "what to connect is each name once, with the kind its template or its code host signs in with",
       ctx do
    assert [%{name: "Help desk", kind: nil, steps: ["call"]}] ==
             Missing.wanted(draft(" Help desk"), ctx.site.id)

    [call, log] = draft()["steps"]
    again = %{call | "id" => "again", "settings" => %{"connection" => "help DESK"}}

    issue = %{
      "id" => "issue",
      "type" => "github.new_issue",
      "settings" => %{"connection" => "Our code"}
    }

    of = fn metadata, steps ->
      Missing.wanted(%{"metadata" => metadata, "steps" => steps}, ctx.site.id)
    end

    assert of.(%{}, [call, again, log, issue]) ==
             [
               %{name: "Help desk", kind: nil, steps: ["call", "again"]},
               %{name: "Our code", kind: "github", steps: ["issue"]}
             ]

    github = put_in(call, ["settings", "connection"], "GitHub")
    assert [%{name: "GitHub", kind: "bearer"}] = of.(%{"template" => "review_pull"}, [github])

    connection!(ctx, "Help desk")
    assert Missing.wanted(draft(), ctx.site.id) == []
    assert Missing.wanted(draft(), nil) == []
  end

  test "it asks the database once, and not at all when no step names a connection", ctx do
    {[%{id: "call", name: "Ask the desk"}], read} =
      queries(fn -> Missing.steps(draft(), ctx.site.id) end)

    assert [_one] = read

    for none <- [draft(""), draft(nil), %{}, nil] do
      assert {[], []} = queries(fn -> Missing.steps(none, ctx.site.id) end)
    end
  end
end
