# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.WebhookTest do
  @moduledoc """
  A webhook trigger's address (#15): a call signed with its secret starts a run, a bad or missing
  signature and an old one are refused and stored as refused, a replayed call starts nothing, a
  wrong address answers 404, and the secret never appears in a stored signal.
  """

  # serve_localhost!/1 caches the master site for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Signal
  alias MishkaAutomation.Triggers.Secret

  setup :serve_localhost!

  setup %{site: site} do
    ctx = live_workflow(%{"type" => "manual"}, site: site)

    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "hmac_sha256"}},
        actor: ctx.admin,
        tenant: site.id
      )

    Map.merge(ctx, %{trigger: trigger, secret: trigger.__metadata__.secret})
  end

  defp path(trigger, token \\ nil),
    do: "/webhooks/automation/#{trigger.id}/#{token || trigger.secret_hint}"

  defp post_signed(ctx, body, opts \\ []) do
    timestamp = to_string(Keyword.get(opts, :at, System.system_time(:second)))
    signature = Keyword.get(opts, :signature, Secret.signature(ctx.secret, timestamp, body))

    build_conn_for_host()
    |> put_req_header("content-type", "application/json")
    |> put_req_header("x-mishka-timestamp", timestamp)
    |> put_req_header("x-mishka-signature", "sha256=" <> signature)
    |> then(fn conn ->
      case opts[:event_id] do
        nil -> conn
        id -> put_req_header(conn, "x-mishka-event-id", id)
      end
    end)
    |> post(path(ctx.trigger), body)
  end

  defp json_conn, do: put_req_header(build_conn_for_host(), "content-type", "application/json")

  defp signals(ctx),
    do:
      Signal
      |> Ash.Query.sort(inserted_at: :asc)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

  defp runs(ctx), do: MishkaAutomation.list_runs!(actor: ctx.admin, tenant: ctx.site.id)

  describe "a form, which GitHub can send too" do
    defp post_form(ctx, body) do
      timestamp = to_string(System.system_time(:second))

      build_conn_for_host()
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> put_req_header("x-mishka-timestamp", timestamp)
      |> put_req_header(
        "x-mishka-signature",
        "sha256=" <> Secret.signature(ctx.secret, timestamp, body)
      )
      |> post(path(ctx.trigger), body)
    end

    test "starts a run with the JSON object its payload field holds", ctx do
      event = %{"action" => "opened", "issue" => %{"number" => 7, "title" => "50% off & more"}}
      body = URI.encode_query(%{"payload" => JSON.encode!(event)})

      assert json_response(post_form(ctx, body), 202)["result"] == "started"
      assert [%{input: ^event}] = runs(ctx)
    end

    test "arrives as its text when the field holds no object, or is not there", ctx do
      for body <- ["payload=hello", "payload=%5B1%5D", "order=42"] do
        assert json_response(post_form(ctx, body), 202)["result"] == "started"
      end

      assert ctx |> runs() |> Enum.map(& &1.input["body"]) |> Enum.sort() ==
               ["order=42", "payload=%5B1%5D", "payload=hello"]
    end
  end

  test "a signed call starts a run with its body as the input", ctx do
    conn = post_signed(ctx, ~s({"order": 42}), event_id: "evt-1")

    assert %{"result" => "started", "run" => number} = json_response(conn, 202)
    assert [run] = runs(ctx)
    assert run.number == number
    assert run.started_by_kind == :webhook
    assert run.input == %{"order" => 42}
    assert [%Signal{outcome: :started, event_id: "evt-1", source: "webhook"}] = signals(ctx)
  end

  test "a replayed call starts nothing", ctx do
    body = ~s({"order": 42})
    at = System.system_time(:second)

    assert json_response(post_signed(ctx, body, at: at), 202)

    for run <- runs(ctx),
        do: MishkaAutomation.cancel_run!(run, actor: ctx.admin, tenant: ctx.site.id)

    assert %{"result" => "repeated"} = json_response(post_signed(ctx, body, at: at), 200)
    assert length(runs(ctx)) == 1
  end

  test "a bad, missing or old signature is refused and stored as refused", ctx do
    assert %{"error" => "refused"} = json_response(post_signed(ctx, "{}", signature: "00"), 401)

    old = System.system_time(:second) - 3600
    assert %{"note" => note} = json_response(post_signed(ctx, "{}", at: old), 401)
    assert note =~ "replay"

    unsigned =
      build_conn_for_host()
      |> put_req_header("content-type", "application/json")
      |> post(path(ctx.trigger), "{}")

    assert json_response(unsigned, 401)
    assert runs(ctx) == []
    assert [%{outcome: :refused}, %{outcome: :refused}, %{outcome: :refused}] = signals(ctx)
  end

  test "a wrong address answers 404 and stores nothing", ctx do
    conn = json_conn() |> post(path(ctx.trigger, "nottheone"), "{}")
    assert json_response(conn, 404)

    conn = json_conn() |> post("/webhooks/automation/#{Ash.UUID.generate()}/x", "{}")
    assert json_response(conn, 404)
    assert signals(ctx) == []
  end

  test "a secret address starts a run only with the whole secret", ctx do
    {:ok, trigger} =
      MishkaAutomation.add_trigger(
        %{workflow_id: ctx.workflow.id, type: "webhook", settings: %{"verify" => "address"}},
        actor: ctx.admin,
        tenant: ctx.site.id
      )

    assert json_response(json_conn() |> post(path(trigger), "{}"), 404)

    whole = trigger.__metadata__.secret
    assert json_response(json_conn() |> post(path(trigger, whole), "{}"), 202)
  end

  test "the secret is in no stored signal", ctx do
    post_signed(ctx, Jason.encode!(%{"token" => ctx.secret, "name" => "x"}))
    [signal] = signals(ctx)

    refute inspect(signal) =~ ctx.secret
    assert signal.payload["token"] == "[hidden]"
  end
end
