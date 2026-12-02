# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.SandboxTest do
  @moduledoc """
  A sandbox run reads for real and only writes down its outside actions
  (`MishkaAutomation.Engine.Sandbox`): an `http` step sends nothing, in a piece and in a chunk of a
  for-each, and an approval opens no card.
  """

  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.StepTypes.Net

  @url "http://93.184.215.14/hook"

  setup :set_req_test_to_shared

  setup do
    test = self()

    Req.Test.stub(Net, fn conn ->
      send(test, :request_left)
      Req.Test.json(conn, %{"ok" => true})
    end)

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Sandbox"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  defp opts(ctx), do: [actor: ctx.admin, tenant: ctx.site.id]

  defp http(id, group \\ nil),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => "Call " <> id,
      "group" => group || id,
      "settings" => %{
        "url" => @url,
        "method" => "POST",
        "body" => "{\"hello\":true}",
        "headers" => %{"x-trace" => "sandbox"}
      }
    }

  defp approval(id),
    do: %{
      "id" => id,
      "type" => "approval",
      "name" => "Ask " <> id,
      "group" => id,
      "settings" => %{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}
    }

  defp workflow!(ctx, steps, groups, pipes) do
    draft = %{
      "meta" => %{"name" => "Sandbox"},
      "trigger" => %{"type" => "manual"},
      "groups" => groups,
      "steps" => steps,
      "pipes" => pipes
    }

    %{project_id: ctx.project.id, draft: draft}
    |> MishkaAutomation.create_workflow!(opts(ctx))
    |> MishkaAutomation.publish_workflow!(opts(ctx))
  end

  defp start!(ctx, workflow, input, sandbox) do
    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, input: input, sandbox: sandbox},
        opts(ctx)
      )

    drain()
    Ash.load!(MishkaAutomation.get_run!(run.id, opts(ctx)), :shown_state, opts(ctx))
  end

  defp step_runs(ctx, run) do
    MishkaAutomation.list_step_runs!(opts(ctx))
    |> Enum.filter(&(&1.run_id == run.id))
    |> Enum.sort_by(& &1.inserted_at, DateTime)
  end

  defp plain!(ctx) do
    workflow!(
      ctx,
      [approval("ask"), http("send")],
      [%{"key" => "ask", "name" => "ask"}, %{"key" => "send", "name" => "send"}],
      [%{"from" => "ask", "to" => "send", "on" => "approved"}]
    )
  end

  test "an http step in a sandbox run sends nothing, and an approval opens no card", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_sandbox, :recorded]
      ])

    run = start!(ctx, plain!(ctx), %{}, true)

    refute_received :request_left
    assert run.state == :succeeded
    assert run.shown_state == :sandbox
    assert MishkaAutomation.list_waits!(opts(ctx)) |> Enum.filter(&(&1.run_id == run.id)) == []

    assert [ask, send] = step_runs(ctx, run)
    assert %{recorded: true, outcome: "approved", output: %{"answered_by" => "sandbox"}} = ask

    assert %{recorded: true, outcome: "ok", output: %{"would" => would}} = send
    assert %{"method" => "POST", "url" => @url, "body" => "{\"hello\":true}"} = would
    assert would["headers"]["x-trace"] == "sandbox"

    assert_received {[:mishka_cms, :automation_sandbox, :recorded], ^ref, _, %{why: :person}}

    assert_received {[:mishka_cms, :automation_sandbox, :recorded], ^ref, _,
                     %{why: :effect, type: "http"}}

    messages =
      ctx |> then(&MishkaAutomation.run_journal!(run.id, opts(&1))) |> Enum.map(& &1.message)

    assert Enum.any?(messages, &(&1 =~ "in the sandbox"))
    assert Enum.any?(messages, &(&1 =~ "recorded, not done"))
    assert Enum.any?(messages, &(&1 =~ "answered by the sandbox"))
  end

  test "the same workflow run for real sends its request", ctx do
    workflow = plain!(ctx)
    run = start!(ctx, workflow, %{}, false)

    assert run.state == :waiting
    refute_received :request_left
    assert [%{recorded: false}] = step_runs(ctx, run)
  end

  test "a for-each in chunks in a sandbox run sends nothing for any item", ctx do
    steps = [Map.put(http("post", "each"), "retry", %{"max_attempts" => 1})]

    groups = [
      %{
        "key" => "each",
        "name" => "Each",
        "mode" => "for_each",
        "rules" => %{"items" => "input.items"}
      }
    ]

    run = start!(ctx, workflow!(ctx, steps, groups, []), %{"items" => Enum.to_list(1..60)}, true)

    assert run.state == :succeeded
    refute_received :request_left
  end
end
