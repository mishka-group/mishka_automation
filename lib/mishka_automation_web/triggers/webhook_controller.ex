# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.WebhookController do
  @moduledoc """
  `POST /webhooks/automation/:id/:token`, the address of a webhook trigger (#15, #56). The site is
  the one the request's host names; the trigger must be a webhook of that site, not removed, and
  `token` must be its secret's first eight characters (`secret_hint`), or the whole secret when the
  trigger checks "a secret in the address". Anything else is answered `404` and stores nothing.

  How the call is known to be real is the trigger's `verify`:

    * `hmac_sha256`: the headers `x-mishka-timestamp` (unix seconds) and
      `x-mishka-signature: sha256=<hex>`, the HMAC-SHA256 of `"<timestamp>.<raw body>"` with the
      secret (`MishkaAutomation.Triggers.Secret.signature/3`). A missing or wrong signature, or a
      timestamp more than five minutes away, is refused (`401`) and stored as a `refused` signal.
    * `address`: the whole secret is the address's last part.
    * `none`: anyone with the address.

  **A call from a run of this site.** A "Call a web address" step that calls the site's own
  address sends its run's origin in a signed `x-mishka-origin` header. It is trusted only when its
  signature checks out for this site (`MishkaAutomation.Engine.Origin.verify/2`), and then goes
  on with the call, to a durable or a memory run: the run it starts is one deeper in its chain, a
  run of the same workflow is not started again, and a chain deeper than the site allows starts
  nothing (both `skipped`). Any other header is ignored, and the call starts a new chain.

  **Replays.** A signed call is only good for five minutes, and its id (the `x-mishka-event-id`
  header, else the body's `id`, else the timestamp and signature) starts one run: the same id
  again starts nothing (`repeated`) while the trigger keeps `dedupe`.

  The body is the one `MishkaCmsCore.Runtime.Plugs.RawBody` keeps for a `/webhooks/` request, or
  the body itself when no parser read it; a JSON body a parser read without keeping it is answered
  `400`, and the log says what the endpoint is missing. A JSON object becomes the run's input;
  anything else arrives as `%{"body" => text}`.

  | Answer | When |
  |---|---|
  | `202` | a run started, or waits for a free slot: `%{result: "started" or "queued", run: number}` |
  | `200` | stored, but nothing started: `%{result: outcome, note: sentence}` |
  | `401` | refused: not signed, signed wrong, or too old |
  | `404` | no such webhook on this site |
  | `400` | no body could be read |

  The trigger and its workflow are read from the node's cache
  (`MishkaAutomation.Memory.Triggers`), so a call reads no row until it starts a run.

  ## A memory workflow

  A trigger of a workflow whose live version runs in memory (ADR 0017) starts a memory run
  (`MishkaAutomation.Memory.Fire`) and stores no signal. Its `respond` says what the caller is
  answered: `started` at once, or `output` once the run ended.

  | Answer | When |
  |---|---|
  | `202` | `respond: "started"`: the run started, `%{result: "started", run: key}` (the key is the event id when the call sent one) |
  | `200` | `respond: "output"`: the run ended well, `%{result: "ok", output: the last step's output}`; or nothing started: `%{result: "skipped" or "repeated", note: sentence}` |
  | `502` | `respond: "output"`: the run failed, `%{result: "failed", error: sentence}` |
  | `504` | `respond: "output"`: the run ran past its time limit |
  | `429` | a limit of the workflow, the site or the node is full: `%{error: "busy", reason: "site_limit"}`, with `retry-after: 1`; when the workflow says `on_full: "spill"` the call is fired as a durable one instead |
  | `413` | the body is over the site's `memory.max_input_kb` |
  | `503` | memory runs are off for the site, or the version may not run in memory |
  """

  use Phoenix.Controller, formats: [:json]
  use Gettext, backend: MishkaCmsCore.Gettext
  import Plug.Conn

  require Logger

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Memory.{Fire, Triggers}
  alias MishkaAutomation.Triggers.Secret

  @engine %{private: %{ash_oban?: true}}
  @window 300
  @busy [:rate_limit, :workflow_limit, :site_limit, :node_limit]

  @doc false
  def receive(conn, %{"id" => id, "token" => token}) do
    with %{id: site_id} <- conn.assigns[:current_site],
         {:ok, %{trigger: trigger} = entry} <- trigger(id, site_id),
         secret when is_binary(secret) <- Secret.open(trigger.secret),
         true <- token?(trigger, secret, token),
         {:ok, body, conn} <- raw_body(conn) do
      answer(conn, entry, secret, body)
    else
      :none -> no_raw_body(conn)
      _not_here -> reply(conn, 404, %{error: "not_found"})
    end
  end

  defp trigger(id, site_id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id |> Triggers.entry(site_id) |> webhook()
      :error -> :error
    end
  end

  defp webhook({:ok, %{trigger: %{type: "webhook", removed_at: nil}} = entry}), do: {:ok, entry}
  defp webhook(_other), do: :error

  defp token?(%{settings: %{"verify" => "address"}}, secret, token),
    do: Plug.Crypto.secure_compare(token, secret)

  defp token?(%{secret_hint: hint}, _secret, token) when is_binary(hint),
    do: Plug.Crypto.secure_compare(token, hint)

  defp token?(_trigger, _secret, _token), do: false

  defp answer(conn, %{trigger: trigger} = entry, secret, body) do
    payload = payload(body)

    case verified(conn, trigger, secret, body) do
      {:ok, event_id} ->
        origin = Origin.verify(header(conn, Origin.header()), trigger.site_id)
        start(conn, entry, event_id || payload_id(payload), payload, origin)

      {:refused, note} ->
        refuse(conn, trigger, note, payload)
    end
  end

  defp start(
         conn,
         %{trigger: trigger, workflow: %{live_mode: :memory}} = entry,
         event_id,
         payload,
         origin
       ) do
    wait? = trigger.settings["respond"] == "output"
    event_id = event_id && String.slice(event_id, 0, 200)
    chain = [origin: origin, depth: origin && Origin.next_depth(origin)]

    case Fire.fire(entry, event_id, payload, [wait: wait?, started_by_kind: :webhook] ++ chain) do
      :spill -> hear(conn, trigger, event_id, payload, origin)
      fired -> memory_reply(conn, fired)
    end
  end

  defp start(conn, %{trigger: trigger}, event_id, payload, origin),
    do: hear(conn, trigger, event_id, payload, origin)

  defp memory_reply(conn, {:started, key}),
    do: reply(conn, 202, %{result: "started", run: key})

  defp memory_reply(conn, {:answered, :ok, answer}),
    do: reply(conn, 200, %{result: "ok", output: answer.output})

  defp memory_reply(conn, {:answered, :timeout, answer}),
    do: reply(conn, 504, %{result: "timeout", error: answer.error})

  defp memory_reply(conn, {:answered, outcome, answer}),
    do: reply(conn, 502, %{result: to_string(outcome), error: answer.error})

  defp memory_reply(conn, {kind, note}) when kind in [:skipped, :repeated],
    do: reply(conn, 200, %{result: to_string(kind), note: note})

  defp memory_reply(conn, {:refused, reason}) when reason in @busy do
    conn
    |> put_resp_header("retry-after", "1")
    |> reply(429, %{error: "busy", reason: to_string(reason)})
  end

  defp memory_reply(conn, {:refused, reason}) when reason in [:paused, :draining] do
    conn
    |> put_resp_header("retry-after", "5")
    |> reply(503, %{error: "unavailable", reason: to_string(reason)})
  end

  defp memory_reply(conn, {:refused, :too_large}),
    do: reply(conn, 413, %{error: "too_large"})

  defp memory_reply(conn, {:refused, reason}),
    do: reply(conn, 503, %{error: "unavailable", reason: to_string(reason)})

  defp verified(conn, %{settings: %{"verify" => "hmac_sha256"}}, secret, body) do
    with {:ok, timestamp} <- timestamp(header(conn, "x-mishka-timestamp")),
         "sha256=" <> given <- header(conn, "x-mishka-signature") || :missing,
         expected = Secret.signature(secret, timestamp, body),
         true <- Plug.Crypto.secure_compare(String.downcase(given), expected) do
      {:ok, header(conn, "x-mishka-event-id") || "#{timestamp}:#{expected}"}
    else
      :missing -> {:refused, refusal(:unsigned)}
      {:error, :old} -> {:refused, refusal(:old)}
      {:error, :unsigned} -> {:refused, refusal(:unsigned)}
      _wrong -> {:refused, refusal(:wrong)}
    end
  end

  defp verified(conn, _trigger, _secret, _body), do: {:ok, header(conn, "x-mishka-event-id")}

  defp timestamp(nil), do: {:error, :unsigned}

  defp timestamp(text) do
    with {seconds, ""} <- Integer.parse(text),
         true <- abs(System.system_time(:second) - seconds) <= @window do
      {:ok, text}
    else
      _old_or_not_a_number -> {:error, :old}
    end
  end

  defp refusal(:unsigned), do: gettext("Refused: the call was not signed.")

  defp refusal(:old),
    do: gettext("Refused: the call is more than five minutes old, so it may be a replay.")

  defp refusal(:wrong), do: gettext("Refused: the signature does not match.")

  defp payload(body) do
    case Jason.decode(body) do
      {:ok, %{} = map} -> map
      _not_an_object -> %{"body" => body}
    end
  end

  defp payload_id(%{"id" => id}) when is_binary(id) or is_integer(id), do: to_string(id)
  defp payload_id(_payload), do: nil

  defp hear(conn, trigger, event_id, payload, origin) do
    trigger
    |> Ash.Changeset.for_update(
      :hear,
      %{
        source: "webhook",
        event_id: event_id && String.slice(event_id, 0, 200),
        payload: payload,
        origin: origin,
        depth: origin && Origin.next_depth(origin)
      },
      context: @engine
    )
    |> Ash.update()
    |> heard(conn)
  end

  defp heard({:ok, %{__metadata__: %{signal: %{outcome: outcome, run_id: run_id}}}}, conn)
       when outcome in [:started, :queued] do
    number =
      case Ash.get(MishkaAutomation.Run, run_id, action: :read_any, authorize?: false) do
        {:ok, run} -> run.number
        _gone -> nil
      end

    reply(conn, 202, %{result: to_string(outcome), run: number})
  end

  defp heard({:ok, %{__metadata__: %{signal: %{outcome: outcome, note: note}}}}, conn),
    do: reply(conn, 200, %{result: to_string(outcome), note: note})

  defp heard({:error, error}, conn) do
    Logger.error("Automation webhook failed: #{Exception.message(error)}")
    reply(conn, 500, %{error: "error"})
  end

  defp refuse(conn, trigger, note, payload) do
    MishkaAutomation.store_refused_signal(
      %{
        source: "webhook",
        kind: trigger.type,
        note: note,
        payload: payload,
        trigger_id: trigger.id,
        workflow_id: trigger.workflow_id
      },
      tenant: trigger.site_id,
      context: @engine
    )

    reply(conn, 401, %{error: "refused", note: note})
  end

  # THE BODY AS IT WAS SENT: kept by the endpoint's body reader for a `/webhooks/` request, or not
  # read at all when no parser took its content type. One a parser read without keeping it is gone.
  defp raw_body(conn) do
    case MishkaCmsCore.Runtime.Plugs.RawBody.raw_body(conn) do
      body when is_binary(body) ->
        {:ok, body, conn}

      nil ->
        case read_body(conn, length: 1_000_000) do
          {:ok, body, conn} -> {:ok, body, conn}
          _gone -> :none
        end
    end
  end

  defp no_raw_body(conn) do
    Logger.error(
      "Automation webhook: the request's raw body was not kept. Give the endpoint's Plug.Parsers " <>
        "`body_reader: {MishkaCmsCore.Runtime.Plugs.RawBody, :read_body, []}`."
    )

    reply(conn, 400, %{error: "invalid_body"})
  end

  defp reply(conn, status, body), do: conn |> put_status(status) |> json(body)

  defp header(conn, name) do
    case get_req_header(conn, name) do
      [value | _rest] -> value
      [] -> nil
    end
  end
end
