# When a step runs twice

A step can run a second time. This page says when, what each step does then, and how to make a
step that reaches another system safe.

## When a step runs again

- **A retry.** A step that fails, runs past its time limit, or ends uncertain is tried again, up to
  its `retry.max_attempts` (3 when not set), unless it is marked as one that must not repeat.
  A failure that says another try would fail the same way is not tried again: an address inside
  this network or that is not a web address, or an HTTP answer such as 404 (`StepType.Http`). A
  timeout, a 429 and a 5xx are.
- **A crash.** The server stops, or the job running the step is killed, after the step acted but
  before the engine wrote down its answer. The job runs again and reaches the same step.
- **A person sends the run back** to an earlier step. That is a new visit of the step, with a new
  key, and it is meant to act again.

The first two are repeats of the same visit. The engine gives the step the same **key** both
times: `<run>:<step>:<visit>`, for example
`01a264e8-154d-7fb7-9e08-77df37c34487:send_invoice:1`. A step inside a group's branch has the
branch in it, so two items of a group never share a key.

What a stop of the server does to a step, by the moment it comes (`engine/server_stop_test.exs`
kills the server there, at every step of a run):

| The server stops | Then the step |
|---|---|
| before it reached the other system | runs, once |
| in the middle of its call | is called again with the same key; an **unsafe** step is not: it fails with "The server stopped in the middle of this step", so its `error` path is followed, or the run fails |
| after its answer, before the engine wrote it down | is not run again when it is keyed or unsafe: its kept answer is read |

The engine knows that an unsafe step was called because it writes so on the step's row just before the
call. A for-each runs one branch for each item when its body has an unsafe step, so an item is held to
its one call as any other step is.

**A deploy, or any other normal stop.** The server first finishes what it can: a step at work goes on, and
no new one begins there. A step that is still at work 8 seconds later is cut, as in the table's second row, and
the server that starts takes the run on at once. This uses up none of the step's tries, and the run's log says "The
server stopped while "{step}" worked. The run goes on from there."

A step that waits for a model gets more: all of Oban's grace, less two seconds (13 seconds unless the host set another).
A model that was cut in its answer all the same is asked, and paid, again. An agent's turn says so, "asked again", and
so does the run's log. A call that had not gone out yet, because many began at once, is put back and costs nothing.

This needs a CMS that starts `MishkaCmsCore.Supervision.children(:caches)` before Oban in its application's children. In
one that starts Oban first, a step that ends while the server stops loses its settings and fails there; Automation
writes a warning in the log as it boots.

The server needs that time, so whatever stops it must wait long enough. The 8 seconds begin when Oban is told to stop. The
CMS closes its web pages before that: about 2 seconds, and up to 17 while long requests are open. So give it 30 seconds.
Coolify does ("Stop grace period" in the application's advanced settings). `docker stop` waits only 10, so say
`docker stop --time 30`, or `stop_grace_period: 30s` in a compose file. Steps that often take longer can get more; the
three numbers grow together:

| Setting | Unless set | For steps of 50 seconds |
|---|---|---|
| `config :mishka_automation, MishkaAutomation.Engine.Restart, cut_after:` | 8,000 ms | 50,000 |
| Oban's `shutdown_grace_period:` in the host | 15,000 ms | 60,000 |
| the time until the server is killed | Docker 10 s (too short), Coolify 30 s | 80 s |

The cut never comes later than two seconds before Oban's grace ends, whatever is set.

**A server that is killed, or loses its power,** can say nothing. Its jobs stay marked as running until Oban's Lifeline
gives them back: about 31 minutes in the CMS. Then the run goes on by the same table.

**A stopped run repeats nothing.** Once a run is stopped its running step is not tried again, also
when its server went down and the job is picked up later. The request it had open is closed where it
can be, but an outside service may have got the call already; the run's page says so (ADR 0047).

## What a repeat does, by step type

Every step type that changes something says what a repeat of it does (`repeat:` on
`MishkaAutomation.StepType`). A step type with an effect that says nothing does not compile.

| Word | What a repeat does | The engine |
|---|---|---|
| **harmless** | Nothing new: the step changes nothing outside its run, and gives the same answer again. | Runs it again. Keeps no saved answer for it (it costs no extra queries). |
| **ours** | Nothing new: the step's effect is a row the engine writes once by its key, and the engine delivers it once. | Runs it again; the second row with the same key is never written. |
| **keyed** | Nothing new, **if the receiver honours the key**: the step sends its key, and the receiver must answer the second call with the first call's result. | Keeps the step's answer and tries it again on a failure. |
| **unsafe** | The effect may happen twice. | Tries the step once. A failure or an uncertain end follows the step's `error` path, or stops the run. |

The built-in steps:

| Step | Repeat |
|---|---|
| Write to the log, Choose a path, Run a Lua script, Wait, Health check, Caught, Recover, Approval, Question, Join, Fan out, For each | harmless |
| Notify people, Send a signal, Run another workflow (the engine starts its run once, with its wait) | ours |
| Call a web address, GET or HEAD | harmless (it only reads) |
| Call a web address, any other method | keyed; unsafe when its receiver is set to "Ignores it" |
| Use a CMS tool | unsafe: tried once, so the Audit does not warn about a second call |
| Send a message to a channel | unsafe and tried once, until its channel names the header its service reads a key in ("Header of its key"): then it sends the step's key there and is tried again |

## Agent: each call once

The agent step gives every call of a hub tool its own key, `<run>:<step>:<visit>:<turn>:<call>`, and
the hub runs a tool that changes something at most once under one key (`MishkaAutomation.Hub.Call`,
"A key"). When the server stopped after the tool ended, the resumed step gets the first answer.
When it stopped while the tool ran, nobody can say whether it acted: the tool is not run again, the
model is told, and the run's Turns tab and log say **it may have run**, so a person can look. A tool
that only reads runs again.

## Call a web address: the receiver

An HTTP step with a method other than GET or HEAD sends its key in the `idempotency-key` header. Its
Setup asks what the receiver does with it (**Receiver**):

- **Not known** (the default): the Audit warns while the step may be tried more than once.
- **Honours the key**: the receiver keeps the key with its result and answers a second call with the
  same key with that result, doing nothing again. Stripe, PayPal and many payment and mail
  services do this. The Audit says nothing.
- **Ignores the key**: the engine tries the step once, so the receiver is never called twice for
  one visit.

To check a receiver, send the same request twice with the same key and look at what changed:

```sh
curl -X POST https://api.example.com/orders \
  -H "idempotency-key: check-1" -H "content-type: application/json" -d '{"sku": "A1"}'
curl -X POST https://api.example.com/orders \
  -H "idempotency-key: check-1" -H "content-type: application/json" -d '{"sku": "A1"}'
```

One order, and the same answer both times: it honours the key. Two orders: it ignores it.

## Three safe patterns

For a step whose receiver may not honour its key:

1. **Mark the receiver as one that ignores the key.** The engine then calls it once for a visit, also
   when the server stops in the middle of the call; a failure goes to its `error` path. Tries set to 1
   (`retry.max_attempts`) stop only the retries: a stop of the server still repeats the call.
   Tries emptied again gives the step the workflow's own number back, also after the Audit's "Try it
   once"; an **unsafe** step is tried once whatever Tries says.
2. **Mark one that honours it.** When the receiver honours the key, say so in the step's Setup.
3. **Ask a person first.** A Question or Approval step before it lets a person check the run, and a
   step that went wrong is looked at by a person before anything runs twice.

## For a step type's author

- `repeat: :harmless` only for a type with `effect: :none`.
- `repeat: :keyed`: send `context.key` to the receiver the way it expects (a header or a field).
- `repeat: :ours`: return the effect as rows (`effects:`) and deliver them in `deliver/2`; the
  step itself performs nothing.
- `repeat: :unsafe` when nothing above holds.
- When the answer depends on a step's settings, add `repeat_of/1` (the HTTP step does: a GET is
  harmless); when it depends on a row of the site too, add `repeat_on/2` (a message through a
  channel whose service honours a key).
