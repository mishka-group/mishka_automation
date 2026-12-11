# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.SignalTest do
  @moduledoc """
  "Send a signal": a step starts the workflows listening on its signal with its data filled from
  the run, says which triggers heard it, sends nothing in the sandbox, and a chain of workflows
  that signal each other stops at the site's depth.
  """
  # The job queue and the telemetry handlers are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{Run, StepRun}

  require Ash.Query

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(name: "Signals", actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project, opts: [actor: admin, tenant: site.id]}
  end

  defp workflow!(ctx, name, trigger, steps) do
    draft = %{
      "meta" => %{"name" => name},
      "triggers" => [trigger],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => Enum.map(steps, &Map.put(&1, "group", "g"))
    }

    published_workflow!(
      [name: name, project_id: ctx.project.id, draft: draft],
      ctx.opts
    )
  end

  defp send_step(name, data),
    do: %{
      "id" => "send",
      "type" => "signal",
      "name" => "Send",
      "settings" => %{"name" => name, "data" => data}
    }

  defp wait_step,
    do: %{"id" => "wait", "type" => "delay", "name" => "Wait", "settings" => %{"seconds" => 60}}

  defp runs(ctx, workflow),
    do: Run |> Ash.Query.filter(workflow_id == ^workflow.id) |> Ash.read!(ctx.opts)

  defp step(ctx, run, id),
    do:
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == ^id)
      |> Ash.read_one!(ctx.opts)

  test "a signal starts the workflow that listens on it, with its data filled from the run",
       ctx do
    sender =
      workflow!(ctx, "Sender", %{"type" => "manual"}, [
        send_step("site.down", %{
          "address" => "{{input.address}}",
          "note" => "Site {{input.address}} is down ({{input.code}})",
          "code" => "{{input.code}}",
          "missing" => "{{input.nothing}}"
        })
      ])

    listener =
      workflow!(ctx, "Listener", %{"type" => "signal", "settings" => %{"name" => "site.down"}}, [
        wait_step()
      ])

    _deaf =
      workflow!(ctx, "Deaf", %{"type" => "signal", "settings" => %{"name" => "site.up"}}, [
        wait_step()
      ])

    run =
      start_run!(
        %{workflow_id: sender.id, input: %{"address" => "https://shop.test", "code" => 503}},
        ctx.opts
      )

    drain()

    assert Ash.get!(Run, run.id, ctx.opts).state == :succeeded
    sent = step(ctx, run, "send")
    refute sent.recorded
    assert sent.outcome == "sent"
    assert %{"name" => "site.down", "count" => 1, "depth" => 1, "heard" => [heard]} = sent.output
    assert heard["workflow_id"] == listener.id

    assert [started] = runs(ctx, listener)
    assert started.started_by_kind == :signal
    assert started.signal_depth == 1

    assert started.input == %{
             "address" => "https://shop.test",
             "note" => "Site https://shop.test is down (503)",
             "code" => 503,
             "missing" => nil
           }
  end

  test "in the sandbox the signal is written down and no workflow starts", ctx do
    sender =
      workflow!(ctx, "Sender", %{"type" => "manual"}, [
        send_step("site.down", %{"address" => "{{input.address}}"})
      ])

    listener =
      workflow!(ctx, "Listener", %{"type" => "signal", "settings" => %{"name" => "site.down"}}, [
        wait_step()
      ])

    run =
      start_run!(
        %{workflow_id: sender.id, sandbox: true, input: %{"address" => "https://shop.test"}},
        ctx.opts
      )

    drain()

    sent = step(ctx, run, "send")
    assert sent.recorded

    assert sent.output["would"] == %{
             "signal" => "site.down",
             "data" => %{"address" => "https://shop.test"}
           }

    assert runs(ctx, listener) == []
  end

  test "two workflows that signal each other stop at the site's depth", ctx do
    ref =
      :telemetry_test.attach_event_handlers(self(), [
        [:mishka_cms, :automation_signal, :too_deep]
      ])

    ping =
      workflow!(ctx, "Ping", %{"type" => "signal", "settings" => %{"name" => "ping"}}, [
        "pong" |> send_step(%{}) |> Map.put("retry", %{"max_attempts" => 1})
      ])

    pong =
      workflow!(ctx, "Pong", %{"type" => "signal", "settings" => %{"name" => "pong"}}, [
        "ping" |> send_step(%{}) |> Map.put("retry", %{"max_attempts" => 1})
      ])

    assert MishkaAutomation.signal(ctx.site.id, "ping") == 1
    drain()

    all = runs(ctx, ping) ++ runs(ctx, pong)
    depths = all |> Enum.map(& &1.signal_depth) |> Enum.sort()
    assert depths == [0, 1, 2, 3, 4, 5]

    [last] = Enum.filter(all, &(&1.signal_depth == 5))
    assert last.state == :failed
    assert step(ctx, last, "send").error =~ "the site stops at 5"

    assert_received {[:mishka_cms, :automation_signal, :too_deep], ^ref, %{},
                     %{depth: 6, limit: 5}}
  end

  test "a placeholder alone keeps its value, one in a text is written in" do
    given = %{"steps" => %{"check" => %{"output" => %{"status" => 503, "tags" => ["a"]}}}}

    assert MishkaAutomation.StepType.Helpers.filled(
             %{
               "status" => "{{ steps.check.output.status }}",
               "line" => "got {{steps.check.output.status}} with {{steps.check.output.tags}}",
               "plain" => "text",
               "number" => 3
             },
             given
           ) == %{
             "status" => 503,
             "line" => ~s(got 503 with ["a"]),
             "plain" => "text",
             "number" => 3
           }
  end

  describe "a signal step run again" do
    # A listener whose trigger keeps no dedupe: only the outbox stops a second start.
    defp deaf_to_repeats!(ctx) do
      listener = workflow!(ctx, "Listener", %{"type" => "manual"}, [wait_step()])

      {:ok, _trigger} =
        MishkaAutomation.add_trigger(
          %{
            workflow_id: listener.id,
            type: "signal",
            settings: %{"name" => "site.down"},
            dedupe: false
          },
          ctx.opts
        )

      listener
    end

    defp sender!(ctx),
      do: workflow!(ctx, "Sender", %{"type" => "manual"}, [send_step("site.down", %{})])

    @tag :capture_log
    test "a job killed after the step ran starts the listener once", ctx do
      listener = deaf_to_repeats!(ctx)
      run = start_run!(%{workflow_id: sender!(ctx).id}, ctx.opts)

      :ok = crash_after_step(run, ctx.admin)
      assert runs(ctx, listener) == []

      drain()

      assert Ash.get!(Run, run.id, ctx.opts).state == :succeeded
      assert [%{started_by_kind: :signal}] = runs(ctx, listener)
    end

    test "its effect delivered twice starts the listener once", ctx do
      listener = deaf_to_repeats!(ctx)
      run = start_run!(%{workflow_id: sender!(ctx).id}, ctx.opts)
      drain()

      [effect] =
        MishkaAutomation.Effect
        |> Ash.Query.filter(run_id == ^run.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      context = %{site_id: ctx.site.id, run_id: run.id, key: effect.key, actor: ctx.admin}
      assert :ok = MishkaAutomation.StepType.Signal.deliver(effect.payload, context)
      drain()

      assert [_once] = runs(ctx, listener)
    end
  end
end
