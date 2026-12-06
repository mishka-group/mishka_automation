# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CoreTemplatesTest do
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.DataCase, async: false

  import MishkaAutomation.Test.Engine, only: [drain: 0]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Plugins
  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomation.StepTypes.Net

  require Ash.Query

  # Public addresses written as IPs, so the check needs no DNS; Req.Test answers for them.
  @public "http://93.184.215.14"
  @other "http://93.184.215.15"

  setup :set_req_test_to_shared

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    _project =
      MishkaAutomation.create_project!(%{name: "Monitoring"}, actor: admin, tenant: site.id)

    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp make(ctx, key, answers \\ %{}) do
    MishkaAutomation.create_from_template!(key, %{answers: answers, try: true}, ctx.opts)
  end

  defp try!(ctx, workflow, input) do
    run =
      MishkaAutomation.start_run!(
        %{workflow_id: workflow.id, sandbox: true, input: input},
        ctx.opts
      )

    drain()
    {Ash.get!(Run, run.id, ctx.opts), steps(ctx, run)}
  end

  defp steps(ctx, run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read!(ctx.opts)
    |> Map.new(&{&1.step_id, &1})
  end

  test "every core template builds, publishes and lists its steps", ctx do
    for module <- MishkaAutomation.Templates.Core.templates() do
      key = Plugins.key(module)
      workflow = make(ctx, key, %{})
      assert workflow.draft_problems == [], "#{key}: #{inspect(workflow.draft_problems)}"

      assert {:ok, %{state: :active}} =
               MishkaAutomation.publish_workflow(workflow, %{}, ctx.opts)
    end
  end

  test "watching a site checks it in the sandbox and asks nobody while it is well", ctx do
    Req.Test.stub(Net, &Plug.Conn.send_resp(&1, 200, "ok"))
    workflow = make(ctx, "watch_site", %{"address" => @public, "approver" => "role:publisher"})

    assert workflow.draft["trigger"]["type"] == "schedule"

    assert [_check, %{"settings" => %{"answered_by" => ["role:publisher"]}}] =
             workflow.draft["steps"]

    {run, steps} = try!(ctx, workflow, %{})
    assert run.state == :succeeded
    assert steps["check"].outcome == "healthy"
    refute Map.has_key?(steps, "tell")
  end

  test "a site address that is not a web address is refused with its sentence", ctx do
    assert {:error, error} =
             MishkaAutomation.create_from_template(
               "watch_site",
               %{answers: %{"address" => "ftp://x"}},
               ctx.opts
             )

    assert Exception.message(error) =~ "http"
  end

  test "calling a service after one approval only writes the call down in the sandbox", ctx do
    Req.Test.stub(Net, fn _conn -> flunk("a sandbox run sent a request") end)
    workflow = make(ctx, "call_after_approval", %{"path" => "/hooks/in"})

    assert [%{kind: :connection, name: "The service"}] =
             MishkaAutomation.Templates.CallAfterApproval.info().needs

    call = Enum.find(workflow.draft["steps"], &(&1["id"] == "call"))
    assert call["settings"]["connection"] == "The service"
    assert call["settings"]["url"] == "/hooks/in"

    {run, steps} = try!(ctx, workflow, %{"message" => "Hello"})
    assert run.state == :succeeded
    assert steps["approve"].output["answered_by"] == "sandbox"
    assert steps["call"].recorded
  end

  test "checking a list of addresses checks each item and gathers the answers", ctx do
    Req.Test.stub(Net, fn conn ->
      case conn.host do
        "93.184.215.14" -> Plug.Conn.send_resp(conn, 200, "ok")
        _other -> Plug.Conn.send_resp(conn, 503, "down")
      end
    end)

    workflow = make(ctx, "check_addresses")
    assert MishkaAutomation.Templates.CheckAddresses.info().settings == nil

    {run, _steps} =
      try!(ctx, workflow, %{"addresses" => [%{"address" => @public}, %{"address" => @other}]})

    assert run.state == :succeeded

    outcomes =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == "check")
      |> Ash.read!(ctx.opts)
      |> Enum.map(& &1.outcome)
      |> Enum.sort()

    assert outcomes == ["healthy", "unhealthy"]
  end
end
