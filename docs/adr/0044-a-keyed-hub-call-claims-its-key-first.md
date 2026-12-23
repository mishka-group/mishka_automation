# 44. A keyed hub call claims its key before its tool runs

2026-12-21. #273, after ADR 0043.

## Why

An agent's turn was saved after its tools ran. When the node stopped between a tool and that save,
the resumed step ran the tool again, or asked the model again and got new calls: two projects, two
mails. The run engine's steps have a key a receiver can honour (`docs/when-a-step-runs-twice.md`);
a hub tool is an Ash action and had none.

## The decision

1. **The turn is saved before its tools run.** The loop tells the model's message before it runs
   the first call, and the turn is upserted there with each call `started`. A resumed piece finds
   the same calls with the same ids, and the model is not asked again.
2. **A call may carry a key.** `Hub.Call.run/4` takes `key:`; an agent step sends
   `run:step:visit:turn:call`. The door claims it (`HubClaim`, one row a site and key) after every
   check and before the action, and finishes the claim with the sealed answer.
3. **A second call never runs the tool.** Done: the first answer, failed ones too. Started and not
   done: refused as `uncertain`, since the tool may have run; the model is told, the Turns tab and
   the step's log tell the person. Another person, tool or input: refused as `key_reused`.
4. **Uncertain is not retried by us.** The door cannot know whether an action that lost its end
   acted. A model that wants it again makes a new call, which passes the whole fence again.
5. **Reads take no claim**, and neither does a call with no key: they cost what they did.

The claim is one insert that a second one skips (`upsert_condition false`), not an insert that
fails on the unique index: a failed insert would abort a transaction the call runs in.

A failed answer is kept as well: an action may have acted before it failed, so running it again
under the same key could do the first part twice. Only a call refused before its tool ran frees
its key.

## Added on 2026-12-23: an outside agent's key (#64)

An outside agent may send a key too: `call_tool`'s `key`, `_meta` on a tool listed by its own name,
or `hub.call`'s third argument. It is claimed under the agent's sign-in and person, so two agents
never meet. A tool that asks a person first claims the key as `asked`, naming the call that waits;
the yes makes it `started` before the tool runs. A no is the answer from then on, and a call its
checks refuse after the yes frees the key, as in 3.

## What it costs

- Two writes more for each keyed change, and one more save for a turn that calls tools.
- A node that stops in the tool leaves a call nobody can say the end of. It is said plainly and not
  hidden behind a retry.
- An outside MCP server is not sent the key (MCP names no field for it): the claim keeps us from
  calling it twice, no more.
- Claims are kept 7 days. A run resumed later than that could run an unsaved call again.
