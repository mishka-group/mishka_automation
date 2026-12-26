# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.MemoryWebhookTest do
  @moduledoc """
  A webhook of a memory workflow (#142): its call starts a memory run and stores no row; it is
  answered with what its "Answer the caller" step hands out when the trigger says
  `respond: "output"`, never with another step's output or why it failed, or at once; a full
  limit answers 429 with Retry-After and its event id may come again, memory runs turned off
  answer 503, a repeated event id starts nothing, a body its input shape does not take is refused in the
  durable mode's words, and a paused workflow is seen at once though the trigger is kept in memory.
  """

  # serve_localhost!/1 caches the master site for the whole node; the sites list is global.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.{Memory, Run, Signal}
  alias MishkaAutomation.Memory.Admission
  alias MishkaCmsCore.Settings

  setup :serve_localhost!

  setup %{site: site} do
    {:ok, _on} = Settings.put(Memory.sites_key(), [site.id])
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(name: "Memory", actor: admin, tenant: site.id)

    draft = %{
      "meta" => %{"name" => "Route a payment"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [
        %{"key" => "known", "name" => "Known"},
        %{"key" => "said", "name" => "Said"},
        %{"key" => "after", "name" => "After"}
      ],
      "steps" => [
        %{
          "id" => "known",
          "group" => "known",
          "name" => "Known currency",
          "type" => "condition",
          "settings" => %{
            "match" => "all",
            "rules" => [%{"path" => "input.currency", "op" => "eq", "value" => "EUR"}]
          }
        },
        %{
          "id" => "said",
          "group" => "said",
          "name" => "Said",
          "type" => "flow.answer",
          "settings" => %{"values" => %{"message" => "order {{input.id}}"}}
        },
        %{
          "id" => "after",
          "group" => "after",
          "name" => "After",
          "type" => "flow.log",
          "settings" => %{"message" => "inner {{input.currency}}"}
        }
      ],
      "pipes" => [
        %{"from" => "known", "to" => "said", "on" => "true"},
        %{"from" => "said", "to" => "after"}
      ],
      "limits" => %{"run_mode" => "memory"}
    }

    made = %{site: site, admin: admin, project: project, draft: draft}
    Map.put(made, :workflow, published!(made, draft))
  end

  defp published!(ctx, draft),
    do:
      published_workflow!(
        name: "Route a payment",
        project_id: ctx.project.id,
        draft: draft,
        actor: ctx.admin,
        tenant: ctx.site.id
      )

  defp webhook!(ctx, respond) do
    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{
          workflow_id: ctx.workflow.id,
          type: "webhook",
          settings: %{"verify" => "address", "respond" => respond}
        },
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    "/webhooks/automation/#{trigger.id}/#{trigger.__metadata__.secret}"
  end

  defp call(address, body, event_id \\ nil, prefer \\ nil) do
    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> then(&if(event_id, do: put_req_header(&1, "x-mishka-event-id", event_id), else: &1))
    |> then(&if(prefer, do: put_req_header(&1, "prefer", prefer), else: &1))
    |> post(address, body)
  end

  defp rows(ctx, resource), do: Ash.read!(resource, tenant: ctx.site.id, authorize?: false)

  test "a call is answered with what its Answer step hands out, and stores no run and no signal",
       ctx do
    address = webhook!(ctx, "output")

    assert %{"result" => "answered", "answer" => %{"message" => "order 7"}} ==
             json_response(call(address, ~s({"id": 7, "currency": "EUR"})), 200)

    # No Answer step on this path: the word alone, not what the last step gave.
    assert %{"result" => "ended", "answer" => nil} ==
             json_response(call(address, ~s({"id": 8, "currency": "JPY"})), 200)

    assert rows(ctx, Run) == []
    assert rows(ctx, Signal) == []
  end

  test "a trigger that answers at once says the run started, by its event id", ctx do
    address = webhook!(ctx, "started")
    ref = watch_telemetry([[:mishka_cms, :automation_memory, :run, :stop]])

    assert %{"result" => "started", "run" => "evt-1"} =
             json_response(call(address, ~s({"currency": "EUR"}), "evt-1"), 202)

    assert_receive {_stop, ^ref, _measurements, %{run_key: "evt-1", outcome: :ok}}

    assert %{"result" => "repeated"} =
             json_response(call(address, ~s({"currency": "EUR"}), "evt-1"), 200)
  end

  test "a full limit answers 429 with Retry-After, its event id may come again, and a site taken off the memory sites runs it durable",
       ctx do
    address = webhook!(ctx, "output")
    limits = MishkaAutomation.Settings.Defaults.memory(ctx.site.id)

    held = {Ecto.UUID.generate(), nil}
    for _place <- 1..limits.at_once, do: {:ok, []} = Admission.take(ctx.site.id, held, limits)

    conn = call(address, ~s({"currency": "EUR"}), "evt-busy")
    assert %{"error" => "busy", "reason" => "site_limit"} = json_response(conn, 429)
    assert get_resp_header(conn, "retry-after") == ["1"]

    for _place <- 1..limits.at_once, do: Admission.untake(ctx.site.id, elem(held, 0))

    assert %{"result" => "answered"} =
             json_response(call(address, ~s({"currency": "EUR"}), "evt-busy"), 200)

    {:ok, _off} = Settings.put(Memory.sites_key(), [])
    MishkaAutomation.Test.Memory.gate_heard()

    assert %{"result" => "running", "location" => _address} =
             json_response(call(address, ~s({"currency": "EUR"}), "evt-off", "wait=0"), 202)

    assert %{spilled: 1, refused: 1} = Memory.Stats.counts(ctx.workflow.id)
    Oban.drain_queue(queue: :automation)
    assert [%{mode: :durable}] = rows(ctx, MishkaAutomation.Run)
  end

  test "a body the workflow's input shape does not take starts nothing and says why, in both modes",
       ctx do
    shape = %{
      "fields" => [
        %{"name" => "id", "type" => "integer", "label" => "Number", "required" => true},
        %{"name" => "currency", "type" => "string", "label" => "Currency", "default" => "EUR"}
      ]
    }

    said =
      for mode <- ["memory", "durable"] do
        draft = ctx.draft |> Map.put("inputs", shape) |> Map.put("limits", %{"run_mode" => mode})
        ctx = %{ctx | workflow: published!(ctx, draft)}
        address = webhook!(ctx, "output")

        assert %{"result" => "failed", "note" => note} =
                 json_response(call(address, ~s({"id": "seven"}), "evt-shape"), 200)

        if mode == "memory", do: takes_the_shape(ctx, address)
        note
      end

    assert [note, note] = said
    assert note =~ "whole number"
  end

  # The default of the shape is the run's input, and the event id of what was refused may come again.
  defp takes_the_shape(ctx, address) do
    assert rows(ctx, Run) == []
    assert rows(ctx, Signal) == []
    assert %{ok: 0, started: 0} = Memory.Stats.counts(ctx.workflow.id)

    assert %{"result" => "answered", "answer" => %{"message" => "order 7"}} =
             json_response(call(address, ~s({"id": 7}), "evt-shape"), 200)
  end

  test "a paused workflow starts nothing at once, though its trigger is kept in memory", ctx do
    address = webhook!(ctx, "output")
    assert %{"result" => "answered"} = json_response(call(address, ~s({"currency": "EUR"})), 200)

    MishkaAutomation.pause_workflow!(ctx.workflow, actor: ctx.admin, tenant: ctx.site.id)

    assert %{"result" => "skipped", "note" => "The workflow is not live, so it starts nothing."} =
             json_response(call(address, ~s({"currency": "EUR"})), 200)
  end

  test "memory runs paused answer 503 with Retry-After, and moved to durable start a durable run",
       ctx do
    address = webhook!(ctx, "output")
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    {:ok, workflow} =
      MishkaAutomation.control_workflow_memory(ctx.workflow, %{memory_state: :paused}, opts)

    conn = call(address, ~s({"currency": "EUR"}), "evt-paused")
    assert %{"error" => "unavailable", "reason" => "paused"} = json_response(conn, 503)
    assert get_resp_header(conn, "retry-after") == ["5"]

    {:ok, _durable} =
      MishkaAutomation.control_workflow_memory(workflow, %{memory_state: :durable}, opts)

    assert %{"result" => "running", "location" => _address} =
             json_response(call(address, ~s({"currency": "EUR"}), "evt-paused", "wait=0"), 202)

    Oban.drain_queue(queue: :automation)
    assert [%{mode: :durable}] = rows(ctx, MishkaAutomation.Run)
    assert %{refused: 1, spilled: 1} = Memory.Stats.counts(workflow.id)
  end
end
