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
  `400`, and the log says what the endpoint is missing. A JSON object becomes the run's input, and
  so does the one in the `payload` field of a form (`application/x-www-form-urlencoded`), the other
  way GitHub sends an event; anything else arrives as `%{"body" => text}`.

  | Answer | When |
  |---|---|
  | `202` | a run started, or waits for a free slot: `%{result: "started" or "queued", run: number}` |
  | `202` | kept for the next run of a trigger that gathers its calls: `%{result: "gathered"}` |
  | `200` | stored, but nothing started: `%{result: outcome, note: sentence}` |
  | `401` | refused: not signed, signed wrong, or too old |
  | `429` | turned away: as many starts of the workflow wait as may (`MishkaAutomation.Triggers.Waiting`), or as many calls to be gathered (`MishkaAutomation.Triggers.Gather`), `%{error: "busy", reason: "starts_waiting"}` with `retry-after: 60`; send it again then |
  | `429` | over a limit of words from outside (`MishkaAutomation.Guard.Limits`): `%{error: "limited", note: sentence}`, with `retry-after` until the next day of the site |
  | `404` | no such webhook on this site |
  | `400` | no body could be read |

  The trigger and its workflow are read from the node's cache
  (`MishkaAutomation.Memory.Triggers`), so a call reads no row until it starts a run.

  **A flood.** While a node knows that the workflow is full, a call is counted and answered 429
  before any row is read or written (`MishkaAutomation.Triggers.TurnedAway`). A call refused for its
  signature is kept as a signal at most 60 times a minute for a trigger and counted past that, so
  whoever knows an address cannot fill the log.

  ## With the run's answer

  A trigger whose `respond` is `output` answers with what the workflow's "Answer the caller" step
  hands out (#146, `MishkaAutomation.Run.Answer`), and never with anything else of the run: a run
  that failed says so, not why. The call waits as long as its `prefer: wait=<seconds>` header asks
  (RFC 7240), at most 30 seconds, and 10 when it asks nothing; `prefer: respond-async` waits not at
  all. The body is `%{result: word, answer: map or null, run: number}`.

  | Answer | When |
  |---|---|
  | `200` | `answered`, or `ended`: the run ended well and no Answer step was on its way |
  | `202` | `running` or `waiting` (for a person, a time or another run): the answer is not there yet. `location`, and `location` in the body, is the address to ask later, `retry-after` when |
  | `502` | `failed` or `stopped` |
  | `503` | the workflow can't run now, since something its steps need is missing, such as a tool that is off (`MishkaAutomation.Engine.Needs`): `%{error: "unavailable", reason: "workflow_waits"}`, with `retry-after: 60`. Nothing was started, and the trigger's log says what is missing |

  `GET /webhooks/automation/answers/:token` is that address. It is signed for the run and its site,
  good for seven days, answers the same words, and waits only when the call says `prefer: wait=`.
  Anything else is `404`, another site's address too. Whoever holds the address reads the answer,
  as whoever holds the webhook's secret starts the run.

  The same event id again is told what the first call's run answers, except when the trigger checks
  nothing (`verify: "none"`), where an id could be guessed: that is `repeated`, as before.

  ## A memory workflow

  A trigger of a workflow whose live version runs in memory (ADR 0017) starts a memory run
  (`MishkaAutomation.Memory.Fire`) and stores no signal. Its answer is the same step's, given in the
  call: a memory run is over within seconds and leaves nothing to ask later.

  | Answer | When |
  |---|---|
  | `202` | `respond: "started"`: the run started, `%{result: "started", run: key}` (the key is the event id when the call sent one) |
  | `200` | `respond: "output"`: `%{result: "answered" or "ended", answer: map or null}`; or nothing started: `%{result: "skipped", "repeated" or "failed", note: sentence}`, `failed` for a body the workflow's input shape does not take |
  | `502` | `respond: "output"`: the run `failed` or was `stopped` |
  | `504` | `respond: "output"`: the run ran past its time limit, `timeout` |
  | `429` | a limit of the workflow, the site or the node is full: `%{error: "busy", reason: "site_limit"}`, with `retry-after: 1` (or `%{error: "limited"}`, as above); when the workflow says `on_full: "spill"` the call is fired as a durable one instead |
  | `413` | the body is over the site's `memory.max_input_kb` |
  | `503` | memory runs are off for the site, the version may not run in memory, or something its steps need is missing (`reason: "workflow_waits"`, with `retry-after: 60`): a memory run waits for nothing |
  """

  use Phoenix.Controller, formats: [:json]
  use Gettext, backend: MishkaCmsCore.Gettext
  import Plug.Conn

  require Ash.Query
  require Logger

  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Memory.{Fire, Triggers}
  alias MishkaAutomation.Resources.Actions
  alias MishkaAutomation.{Run, Signal}
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Triggers.{Gather, Secret, TurnedAway}

  @engine %{private: %{ash_oban?: true}}
  @window 300
  @busy [:rate_limit, :workflow_limit, :site_limit, :node_limit]

  @doc false
  def ask(conn, %{"token" => token}) do
    with %{id: site_id} <- conn.assigns[:current_site],
         {:ok, run_id} <- Answer.run_of(token, site_id),
         true <- Switch.on?(site_id) do
      told(conn, run_id, site_id, 0)
    else
      _not_here -> reply(conn, 404, %{error: "not_found"})
    end
  end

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
    payload = payload(conn, body)

    case verified(conn, trigger, secret, body) do
      {:ok, event_id} ->
        origin = Origin.verify(header(conn, Origin.header()), trigger.site_id)
        start(conn, entry, event_id || payload_id(payload), payload, origin)

      {:refused, note} ->
        refuse(conn, trigger, note, payload)
    end
  end

  defp start(conn, %{trigger: trigger, workflow: workflow} = entry, event_id, payload, origin) do
    case Gather.gathers?(trigger) and Actions.Fire.live(trigger, workflow) == :ok do
      true ->
        trigger
        |> Gather.hear(given(event_id, payload, origin))
        |> then(&gathered(conn, &1))

      false ->
        begin(conn, entry, event_id, payload, origin)
    end
  end

  defp gathered(conn, :gathered), do: reply(conn, 202, %{result: "gathered"})
  defp gathered(conn, {:turned_away, _note}), do: turned_away(conn)

  defp gathered(conn, :repeated),
    do: reply(conn, 200, %{result: "repeated", note: Actions.Fire.repeated_note()})

  defp gathered(conn, {:limited, note, seconds}), do: limited(conn, note, seconds)

  defp gathered(conn, {:skipped, note}), do: reply(conn, 200, %{result: "skipped", note: note})

  defp begin(
         conn,
         %{trigger: trigger, workflow: %{live_mode: :memory}} = entry,
         event_id,
         payload,
         origin
       ) do
    event_id = event_id && String.slice(event_id, 0, 200)
    chain = [origin: origin, depth: origin && Origin.next_depth(origin)]

    case Fire.fire(
           entry,
           event_id,
           payload,
           [wait: answers?(trigger), started_by_kind: :webhook] ++ chain
         ) do
      :spill -> hear(conn, trigger, event_id, payload, origin, %{counted: true})
      fired -> memory_reply(conn, fired)
    end
  end

  defp begin(conn, %{trigger: trigger}, event_id, payload, origin) do
    case TurnedAway.full?(trigger.workflow_id) do
      true ->
        :ok = TurnedAway.count(trigger, :turned_away)
        turned_away(conn)

      false ->
        hear(conn, trigger, event_id, payload, origin)
    end
  end

  defp turned_away(conn) do
    conn
    |> put_resp_header("retry-after", "60")
    |> reply(429, %{error: "busy", reason: "starts_waiting"})
  end

  defp limited(conn, note, seconds) do
    conn
    |> put_resp_header("retry-after", to_string(seconds))
    |> reply(429, %{error: "limited", note: note})
  end

  defp memory_reply(conn, {:limited, note, seconds}), do: limited(conn, note, seconds)

  defp memory_reply(conn, {:started, key}),
    do: reply(conn, 202, %{result: "started", run: key})

  defp memory_reply(conn, {:answered, :answered, %{answer: answer}}),
    do: reply(conn, 200, %{result: "answered", answer: answer})

  defp memory_reply(conn, {:answered, :ok, _inner}),
    do: reply(conn, 200, %{result: "ended", answer: nil})

  defp memory_reply(conn, {:answered, :timeout, _inner}),
    do: reply(conn, 504, %{result: "timeout", answer: nil})

  defp memory_reply(conn, {:answered, :cancelled, _inner}),
    do: reply(conn, 502, %{result: "stopped", answer: nil})

  defp memory_reply(conn, {:answered, _failed, _inner}),
    do: reply(conn, 502, %{result: "failed", answer: nil})

  defp memory_reply(conn, {kind, note}) when kind in [:skipped, :repeated, :failed],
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

  defp memory_reply(conn, {:refused, :workflow_waits}), do: cannot_run(conn)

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

  defp payload(conn, body) do
    with :error <- object(body),
         :error <- object(conn.body_params) do
      %{"body" => body}
    end
  end

  defp object(%{"payload" => text}) when is_binary(text), do: object(text)

  defp object(text) when is_binary(text) do
    case JSON.decode(text) do
      {:ok, %{} = map} -> map
      _not_an_object -> :error
    end
  end

  defp object(_no_form), do: :error

  defp payload_id(%{"id" => id}) when is_binary(id) or is_integer(id), do: to_string(id)
  defp payload_id(_payload), do: nil

  defp hear(conn, trigger, event_id, payload, origin, more \\ %{}) do
    trigger
    |> Ash.Changeset.for_update(
      :hear,
      event_id |> given(payload, origin) |> Map.merge(more),
      context: @engine
    )
    |> Ash.update()
    |> heard(conn, trigger, event_id)
  end

  defp given(event_id, payload, origin),
    do: %{
      source: "webhook",
      event_id: event_id && String.slice(event_id, 0, 200),
      payload: payload,
      origin: origin,
      depth: origin && Origin.next_depth(origin)
    }

  defp heard({:ok, %{__metadata__: %{signal: %{outcome: :turned_away}}}}, conn, _trigger, _id),
    do: turned_away(conn)

  defp heard({:ok, %{__metadata__: %{signal: signal}}}, conn, trigger, event_id) do
    cond do
      Actions.Fire.cannot_run?(signal) -> cannot_run(conn)
      seconds = Actions.Fire.limited(signal) -> limited(conn, signal.note, seconds)
      true -> said(conn, signal, trigger, event_id)
    end
  end

  defp heard({:error, error}, conn, _trigger, _event_id) do
    Logger.error("Automation webhook failed: #{Raised.kinds(error)}")
    reply(conn, 500, %{error: "error"})
  end

  # What is missing is the site's own business: the caller hears that it is, not what.
  defp cannot_run(conn) do
    conn
    |> put_resp_header("retry-after", "60")
    |> reply(503, %{
      error: "unavailable",
      reason: "workflow_waits",
      note: gettext("This workflow can't run now.")
    })
  end

  defp said(conn, signal, trigger, event_id) do
    case answers?(trigger) and answering(signal, trigger, event_id) do
      run_id when is_binary(run_id) -> told(conn, run_id, trigger.site_id, Answer.usual())
      _at_once -> started(conn, signal)
    end
  end

  defp started(conn, %{outcome: outcome, run_id: run_id}) when outcome in [:started, :queued] do
    number =
      case Ash.get(Run, run_id, action: :read_any, authorize?: false) do
        {:ok, run} -> run.number
        _gone -> nil
      end

    reply(conn, 202, %{result: to_string(outcome), run: number})
  end

  defp started(conn, %{outcome: outcome, note: note}),
    do: reply(conn, 200, %{result: to_string(outcome), note: note})

  ## The run's answer

  defp answers?(%{settings: settings}), do: settings["respond"] == "output"

  # The run that answers this call: the one it started, or the one its event id started before. An
  # id anyone could guess names no run.
  defp answering(%{outcome: outcome, run_id: run_id}, _trigger, _event_id)
       when outcome in [:started, :queued],
       do: run_id

  defp answering(_signal, %{settings: %{"verify" => "none"}}, _event_id), do: nil

  defp answering(%{outcome: :repeated}, trigger, event_id) do
    Signal
    |> Ash.Query.filter(
      trigger_id == ^trigger.id and event_id == ^event_id and outcome in [:started, :queued]
    )
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.select([:id, :run_id])
    |> Ash.Query.limit(1)
    |> Ash.read_one(tenant: trigger.site_id, authorize?: false)
    |> case do
      {:ok, %{run_id: run_id}} -> run_id
      _none -> nil
    end
  end

  defp answering(_signal, _trigger, _event_id), do: nil

  defp told(conn, run_id, site_id, usual) do
    case Answer.wait(site_id, run_id, patience(conn, usual)) do
      {:ok, said} -> conn |> put_resp_header("cache-control", "no-store") |> say(said, site_id)
      :error -> reply(conn, 404, %{error: "not_found"})
    end
  end

  defp say(conn, %{result: result} = said, site_id) when result in [:running, :waiting] do
    address = Answer.address(conn.assigns.current_site.host, site_id, said.run_id)

    conn
    |> put_resp_header("location", address)
    |> put_resp_header("retry-after", if(result == :running, do: "5", else: "60"))
    |> reply(202, said |> body() |> Map.put(:location, address))
  end

  defp say(conn, %{result: result} = said, _site_id) when result in [:failed, :stopped],
    do: reply(conn, 502, body(said))

  defp say(conn, said, _site_id), do: reply(conn, 200, body(said))

  defp body(said), do: %{result: to_string(said.result), answer: said.answer, run: said.number}

  # How long the caller waits, in milliseconds: its `prefer` header, or `usual`.
  defp patience(conn, usual) do
    asked = conn |> get_req_header("prefer") |> Enum.join(",") |> String.downcase()

    case Regex.run(~r/(?:^|[,;\s])wait\s*=\s*"?(\d{1,6})/, asked) do
      [_all, seconds] -> String.to_integer(seconds) * 1000
      nil -> if asked =~ "respond-async", do: 0, else: usual
    end
  end

  defp refuse(conn, trigger, note, payload) do
    if TurnedAway.logs?(trigger) do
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
    end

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
