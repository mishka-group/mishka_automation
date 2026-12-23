# Chats: how a platform joins Automation

What a chat platform tells a site and what a site says in a chat pass one door
(`MishkaAutomation.Channels`, [ADR 0056](adr/0056-a-chat-is-heard-and-answered-through-one-door.md)).
**Built today:** the contract of a platform, the two shapes, the events, the live topic, the permissions
and the pages' addresses. **Not built yet:** a site's accounts and rooms, the address a platform calls,
the sends, and every platform (#46 to #51). Until then `Channels.deliver/4` answers `{:error, sentence}`.

```text
platform ── request ──▶ verify ▶ handshake ▶ heard ──▶ a row ──▶ "automation:channel:heard" ──▶ who takes it
platform ◀── send ◀── render ◀── the room's queue ◀── Channels.deliver(site_id, room_id, message, key)
```

## Who does what

| | Does | Never |
|---|---|---|
| **The platform** (`Channels.Platform`) | proves a request, reads it into `Heard`, writes a `Message` as payloads, sends one, says how it ended | keeps a row, retries, starts a process, asks who may do what |
| **Automation** | the account and its sealed secrets, the row of each event, once each, the rooms, the order, the tries, the pause, the log | reads a platform's own fields |
| **Who takes it** (a hook on `"automation:channel:heard"`) | decides what a message starts, for the person it names | trusts the text, or acts twice for one `{account_id, event_id}` |

## The callbacks of a platform

| Callback | Answers |
|---|---|
| `verify(request, account)` | `:ok` or `{:error, :unsigned \| :wrong \| :old}`; use `Channels.Proof` |
| `handshake(request, account)`, optional | `{:reply, status, content_type, body}` when the platform only asks whether the address is there |
| `heard(request, account)` | `{:ok, [heard]}`, an empty list for what is nothing for this site |
| `setup(account)`, `teardown(account)` (optional) | checks the secret and tells the platform where to call; ends that |
| `render(message, account)` | the platform's payloads, a long text in parts, the buttons on the last |
| `send(payload, room, account)`, `edit(payload, room, message_id, account)` (optional) | `{:ok, id}`, `{:wait, seconds}`, `{:refused, why}`, `{:down, why}`, `{:uncertain, why}` |
| `link_hint(code, account)` | what a person does in the chat with the code that links their account |

An account and a request are plain values: a platform is tested with no database and no network
([testing-plugins.md](testing-plugins.md), "A chat platform that hears"). Their secrets, headers and
body are not in `inspect/1`.

## The pages

| Address, under `/admin/dashboard/automation` | Page | Opens with |
|---|---|---|
| `/bots` | Bots (#38) | `automation:bots` or `automation:channels` |
| `/bots/:id` | One bot (#59) | `automation:bots` |
| `/bots/teams/:id` | One team (#58) | `automation:bots` |
| `/bots/channels/:platform` | One chat platform (#60) | `automation:channels` |
| `/bots/channels/:platform/connect` | Connect it (#61) | `automation:channels:write` |

They follow `MishkaAutomation.Topics.bots/1`. A part that is not built is drawn pale with what it waits
for (`MishkaAutomationWeb.Components.later/1`), never left out in silence.
