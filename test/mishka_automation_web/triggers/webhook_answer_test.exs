# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.WebhookAnswerTest do
  @moduledoc """
  A webhook of a durable workflow that answers its caller (#146): with what the "Answer the caller"
  step hands out when that comes within the wait the call names, else `202` with a signed address
  that answers later on this site alone; a failed or stopped run says so and not why; a repeated
  event id is told the first run's answer, unless anyone may call the trigger.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Test.AtWork
  alias MishkaAutomation.Triggers.Defaults
  alias MishkaAutomation.Workflow.{Definition, Draft}
  alias MishkaCmsCore.Settings

  setup :serve_localhost!

  setup ctx do
    AtWork.listen()
    plug_in(:step_types, MishkaAutomation.Test.Hooks.AtWorkSteps)
    automation_site(ctx)
  end

  setup ctx do
    draft = %{
      "meta" => %{"name" => "Answers"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{"id" => "works", "type" => "test.at_work", "name" => "Works", "group" => "main"},
        %{
          "id" => "told",
          "type" => "flow.answer",
          "name" => "Told",
          "group" => "main",
          "settings" => %{"values" => %{"order" => "{{input.id}}", "said" => "accepted"}}
        }
      ],
      "pipes" => []
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    %{workflow: workflow}
  end

  defp webhook!(ctx, verify \\ "address") do
    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{
          workflow_id: ctx.workflow.id,
          type: "webhook",
          settings: %{"verify" => verify, "respond" => "output"}
        },
        opts(ctx)
      )

    secret = trigger.__metadata__.secret
    token = if verify == "address", do: secret, else: trigger.secret_hint
    "/webhooks/automation/#{trigger.id}/#{token}"
  end

  defp call(address, prefer, body \\ ~s({"id": 7, "note": "inner"})) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("prefer", prefer)
    |> post(address, body)
  end

  defp later(address, prefer \\ nil) do
    build_conn_for_host()
    |> then(&if(prefer, do: put_req_header(&1, "prefer", prefer), else: &1))
    |> get(URI.parse(address).path)
  end

  defp at_work do
    assert_receive {:at_work, "works", pid}
    pid
  end

  defp finish(works, answer \\ {:ok, %{outcome: "ok", output: %{"secret" => "inner"}}}),
    do: AtWork.finish(works, answer)

  defp run!(ctx) do
    [run] = MishkaAutomation.list_runs!(opts(ctx))
    run
  end

  test "an answer within the wait is the response, and only what the step hands out", ctx do
    address = webhook!(ctx)
    waiting = watch_telemetry([Answer.waiting_event()])
    caller = Task.async(fn -> call(address, "wait=20") end)
    assert_receive {_event, ^waiting, _none, _meta}

    jobs = Task.async(fn -> drain() end)
    finish(at_work())
    conn = Task.await(caller)
    Task.await(jobs)

    assert json_response(conn, 200) == %{
             "result" => "answered",
             "answer" => %{"order" => 7, "said" => "accepted"},
             "run" => run!(ctx).number
           }

    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "one that takes longer is told where to ask, and that address answers later", ctx do
    conn = ctx |> webhook!() |> call("respond-async")

    assert %{"result" => "running", "answer" => nil, "location" => address} =
             json_response(conn, 202)

    assert get_resp_header(conn, "location") == [address]
    assert get_resp_header(conn, "retry-after") == ["5"]
    assert address =~ ctx.site.host

    assert %{"result" => "running"} = json_response(later(address), 202)

    jobs = Task.async(fn -> drain() end)
    works = at_work()
    waiting = watch_telemetry([Answer.waiting_event()])
    caller = Task.async(fn -> later(address, "wait=20") end)
    assert_receive {_event, ^waiting, _none, _meta}
    finish(works)

    assert %{"result" => "answered", "answer" => %{"order" => 7}} =
             json_response(Task.await(caller), 200)

    Task.await(jobs)
    assert %{"result" => "answered"} = json_response(later(address), 200)
  end

  test "a failed run and a stopped one say so, not why", ctx do
    address = webhook!(ctx)
    %{"location" => failed} = address |> call("wait=0") |> json_response(202)
    jobs = Task.async(fn -> drain() end)
    finish(at_work(), {:error, %{message: "inner: the bank said no", retryable: false}})
    Task.await(jobs)

    assert %{"result" => "failed", "answer" => nil} = body = json_response(later(failed), 502)
    refute inspect(body) =~ "inner"

    %{"location" => stopped, "run" => number} =
      address |> call("wait=0", ~s({"id": 8})) |> json_response(202)

    run = opts(ctx) |> MishkaAutomation.list_runs!() |> Enum.find(&(&1.number == number))
    MishkaAutomation.cancel_run!(run, %{reason: "inner"}, opts(ctx))

    assert %{"result" => "stopped", "answer" => nil} = body = json_response(later(stopped), 502)
    refute inspect(body) =~ "inner"
  end

  test "a repeated event id is told the first run's answer, unless anyone may call", ctx do
    address = webhook!(ctx)
    %{"run" => first} = address |> call("wait=0") |> json_response(202)

    assert %{"result" => "running", "run" => ^first} =
             address |> call("wait=0") |> json_response(202)

    assert [_only] = MishkaAutomation.list_runs!(opts(ctx))

    Settings.put(Defaults.key("signed"), false, site_id: ctx.site.id)
    open = webhook!(ctx, "none")
    %{"result" => "running"} = open |> call("wait=0") |> json_response(202)
    assert %{"result" => "repeated"} = body = open |> call("wait=0") |> json_response(200)
    refute Map.has_key?(body, "location")
  end

  test "another site's address, a changed one and a switched off site answer 404", ctx do
    %{"location" => address} = ctx |> webhook!() |> call("wait=0") |> json_response(202)
    run = run!(ctx)

    theirs = Answer.address(ctx.site.host, create_site!().id, run.id)
    for wrong <- [theirs, address <> "x"], do: assert(json_response(later(wrong), 404))

    {:ok, _off} =
      ["*"]
      |> create_user_with_permissions!(site_id: nil)
      |> MishkaAutomation.Settings.Switch.off(ctx.site.id, "Not now")

    assert json_response(later(address), 404)
  end

  describe "the Audit" do
    defp warned(trigger, step) do
      {:ok, definition} =
        Draft.definition(%{
          "meta" => %{"name" => "Answers"},
          "triggers" => [%{"type" => "webhook", "settings" => trigger}],
          "groups" => [%{"key" => "main", "name" => "Main"}],
          "steps" => [Map.merge(%{"id" => "one", "name" => "One", "group" => "main"}, step)]
        })

      for %{rule: "no_answer"} = found <- Definition.warnings(definition), do: found
    end

    test "warns about a webhook that answers its caller in a workflow with no Answer step" do
      answers = %{"verify" => "address", "respond" => "output"}
      log = %{"type" => "flow.log", "settings" => %{"message" => "x"}}
      told = %{"type" => "flow.answer", "settings" => %{"values" => %{"ok" => true}}}

      assert [%{trigger: 1}] = warned(answers, log)
      assert warned(answers, told) == []
      assert warned(%{answers | "respond" => "started"}, log) == []
    end
  end
end
