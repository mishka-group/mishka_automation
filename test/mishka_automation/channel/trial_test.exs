# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channel.TrialTest do
  @moduledoc """
  "Test it" of a site's own channel (#191): one message really goes out, signed by the connection
  and with a key when the service honours one; it is kept as a test call of the connection by the
  person who pressed it, and a refusal marks the connection refused; an address inside the network
  and a paused connection send nothing; the secret is nowhere in what is kept or logged.
  """
  # A stub of the net is this process's own.
  use MishkaAutomation.Test.Case, async: true

  import ExUnit.CaptureLog

  alias MishkaAutomation.Channel.Trial
  alias MishkaAutomation.ConnectionCall

  @secret "pager-secret-9f3c"
  @values %{"to" => "ops", "subject" => "", "text" => ~s(say "hi")}

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    connection =
      MishkaAutomation.create_connection!(
        %{name: "Pager API", kind: "bearer", secret: @secret, base_url: "https://93.184.215.14"},
        opts
      )

    channel =
      MishkaAutomation.create_channel!(
        %{
          name: "Team pager",
          connection: "Pager API",
          path: "/v2/messages",
          body: ~s({"to": "{{to}}", "text": "{{text}}"}),
          key_header: "Idempotency-Key"
        },
        opts
      )

    %{admin: admin, opts: opts, connection: connection, channel: channel}
  end

  defp calls(ctx), do: Ash.read!(ConnectionCall, ctx.opts)

  defp answering(status) do
    test = self()

    stub_net(fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:sent, conn.method, conn.request_path, conn.req_headers, body})
      Plug.Conn.send_resp(conn, status, "{}")
    end)
  end

  test "sends one message, kept as a test call by the person", ctx do
    answering(200)
    ref = watch_telemetry([Trial.tested_event()])

    {{:ok, test}, log} = with_log(fn -> Trial.send_one(ctx.channel, @values, ctx.admin) end)

    assert %{outcome: :answered, status: 200, message: nil} = test
    assert_received {:sent, "POST", "/v2/messages", headers, body}
    assert JSON.decode!(body) == %{"to" => "ops", "text" => ~s(say "hi")}
    assert {"authorization", "Bearer " <> @secret} in headers
    assert [_key] = for({"idempotency-key", key} <- headers, do: key)

    assert [call] = calls(ctx)
    assert %{source: :test, method: "POST", path: "/v2/messages", status: 200} = call
    assert call.by_id == ctx.admin.id
    assert_received {[:mishka_cms, :automation_channel, :tested], ^ref, _, %{outcome: :answered}}

    for text <- [inspect(call), inspect(test), log], do: refute(text =~ @secret)
  end

  test "a service that refuses the secret marks the connection refused; one that takes it clears it",
       ctx do
    answering(401)

    assert {:ok, %{outcome: :refused, status: 401}} =
             Trial.send_one(ctx.channel, @values, ctx.admin)

    assert Ash.reload!(ctx.connection, ctx.opts).refused_at

    answering(200)
    assert {:ok, %{outcome: :answered}} = Trial.send_one(ctx.channel, @values, ctx.admin)
    refute Ash.reload!(ctx.connection, ctx.opts).refused_at
  end

  test "an answer that is no success says so", ctx do
    answering(404)

    assert {:ok, %{outcome: :failed, status: 404, message: message}} =
             Trial.send_one(ctx.channel, @values, ctx.admin)

    assert unmarked(message) =~ "404"
  end

  test "an address inside the network and a paused connection send nothing", ctx do
    stub_net(fn _conn -> flunk("a test was sent") end)

    MishkaAutomation.create_connection!(
      %{name: "Inside", kind: "bearer", secret: @secret, base_url: "https://10.0.0.7"},
      ctx.opts
    )

    inside = MishkaAutomation.update_channel!(ctx.channel, %{connection: "Inside"}, ctx.opts)

    assert {:ok, %{outcome: :failed, status: nil, message: message}} =
             Trial.send_one(inside, @values, ctx.admin)

    assert message =~ "inside"

    ctx.connection
    |> Ash.Changeset.for_update(:update, %{paused: true}, ctx.opts)
    |> Ash.update!()

    assert {:error, sentence} = Trial.send_one(ctx.channel, @values, ctx.admin)
    assert unmarked(sentence) =~ "is paused"
  end
end
