# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SandboxStandInTest do
  @moduledoc """
  Stand-in answers of a sandbox run: a step answers the outcome and output it was given in place
  of running (a read, each item of a fan-out, a person's step), its step run is marked, and a
  stand-in a step cannot answer, or one given to a real run, is refused with its sentence.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Engine.Sandbox
  alias MishkaAutomation.{Plugins, Run, StepRun}
  alias MishkaAutomation.StepType.{HealthCheck, Http}

  require Ash.Query

  @public "http://93.184.215.14"

  setup :set_req_test_to_shared

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    _project = create_project!(%{name: "Monitoring"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp make(ctx, key, answers \\ %{}),
    do: MishkaAutomation.create_from_template!(key, %{answers: answers, try: true}, ctx.opts)

  defp try!(ctx, workflow, input, stand_ins) do
    run =
      start_run!(
        %{workflow_id: workflow.id, sandbox: true, input: input, stand_ins: stand_ins},
        ctx.opts
      )

    drain()

    steps =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(ctx.opts)

    {Ash.get!(Run, run.id, ctx.opts), steps}
  end

  defp step(steps, id), do: Enum.find(steps, &(&1.step_id == id))

  # The draft of `workflow` with no step set to run for real.
  defp written_down(workflow),
    do:
      Map.update!(workflow.draft, "steps", fn steps ->
        Enum.map(steps, &Map.delete(&1, "sandbox"))
      end)

  test "a read answers its stand-in, not the site, and the path for that answer runs", ctx do
    stub_net(fn _conn -> flunk("a stand-in step asked the site") end)
    workflow = make(ctx, "watch_site", %{"address" => @public, "approver" => "role:publisher"})

    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_sandbox, :stand_in]
      ])

    {run, steps} =
      try!(ctx, workflow, %{}, %{
        "check" => %{"outcome" => "unhealthy", "output" => %{"status" => 503, "reason" => "down"}}
      })

    assert run.state == :succeeded
    check = step(steps, "check")
    assert check.outcome == "unhealthy"
    assert check.recorded
    assert check.output == %{"status" => 503, "reason" => "down", "stand_in" => true}
    assert step(steps, "tell").output["answered_by"] == "sandbox"
    assert run.stand_ins["check"]["outcome"] == "unhealthy"

    assert_received {[:mishka_cms, :automation_sandbox, :stand_in], ^ref, %{},
                     %{step_id: "check", type: "health_check", outcome: "unhealthy"}}
  end

  test "a step type that asks an address of its settings reaches outside, so a sandbox writes it down" do
    asks? = fn module ->
      {:ok, {_module, [imports: calls]}} = module |> :code.which() |> :beam_lib.chunks([:imports])
      {MishkaAutomation.StepType.Net, :request, 1} in calls
    end

    asking = Enum.filter(Plugins.all(:step_types), asks?)
    assert HealthCheck in asking and Http in asking

    for module <- asking do
      assert %{key: key, effect: :outside, sandbox_runs: runs} = Plugins.values(module)
      assert Sandbox.reaches(key) == :outside
      assert runs == Sandbox.runs_for_real?(Plugins.values(module))
    end
  end

  test "an address is only written down, and asked when its author picks that", ctx do
    test = self()

    stub_net(fn conn ->
      send(test, {:asked, conn.host})
      Plug.Conn.send_resp(conn, 200, "Ready")
    end)

    workflow = make(ctx, "watch_site", %{"address" => @public, "approver" => "role:publisher"})

    # The template's author picked it: its try says how the address does.
    {_run, steps} = try!(ctx, workflow, %{}, %{})
    refute step(steps, "check").recorded
    assert_received {:asked, "93.184.215.14"}

    workflow = MishkaAutomation.save_draft!(workflow, written_down(workflow), ctx.opts)
    {_run, steps} = try!(ctx, workflow, %{}, %{})
    check = step(steps, "check")
    assert check.outcome == "healthy" and check.recorded
    assert %{"healthy" => true, "sample" => true, "would" => %{"url" => @public}} = check.output
    refute_received {:asked, _host}
  end

  test "each item of a fan-out answers the stand-in of its step", ctx do
    stub_net(fn _conn -> flunk("a stand-in step asked the site") end)
    workflow = make(ctx, "check_addresses")

    {run, steps} =
      try!(
        ctx,
        workflow,
        %{"addresses" => [%{"address" => @public}, %{"address" => "http://93.184.215.15"}]},
        %{"check" => %{"outcome" => "unhealthy"}}
      )

    assert run.state == :succeeded

    items = Enum.filter(steps, &(&1.step_id == "check"))
    assert items != []

    for item <- items do
      assert item.recorded
      assert item.outcome == "unhealthy"
      assert item.output["stand_in"] == true
    end
  end

  test "a person's step answers its stand-in: a rejection takes the rejected path", ctx do
    stub_net(fn _conn -> flunk("a sandbox run sent a request") end)
    workflow = make(ctx, "call_after_approval", %{"path" => "/hooks/in"})

    {run, steps} =
      try!(ctx, workflow, %{"message" => "Hello"}, %{
        "approve" => %{"outcome" => "rejected", "output" => %{"note" => "Not today"}}
      })

    assert run.state == :cancelled
    approve = step(steps, "approve")
    assert approve.outcome == "rejected"
    assert approve.output["note"] == "Not today"
    refute step(steps, "call")
  end

  test "a stand-in a step cannot answer, or one given to a real run, is refused", ctx do
    workflow = make(ctx, "watch_site", %{"address" => @public})
    {:ok, workflow} = MishkaAutomation.publish_workflow(workflow, %{}, ctx.opts)

    for {stand_ins, sandbox, said} <- [
          {%{"check" => %{"outcome" => "maybe"}}, true, "must answer one of: healthy, unhealthy"},
          {%{"nowhere" => %{"outcome" => "ok"}}, true, "has no step nowhere"},
          {%{"check" => %{"outcome" => "healthy", "output" => "fine"}}, true, "must be a map"},
          {%{"check" => "healthy"}, true, "must give an outcome and an output"},
          {%{"check" => %{"outcome" => "healthy"}}, false, "for a sandbox run only"}
        ] do
      assert {:error, error} =
               MishkaAutomation.start_run(
                 %{workflow_id: workflow.id, sandbox: sandbox, stand_ins: stand_ins},
                 ctx.opts
               )

      assert unmarked(Exception.message(error)) =~ said
    end
  end
end
