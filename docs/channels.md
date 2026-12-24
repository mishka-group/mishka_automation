# Chats: how a platform joins Automation

What a chat platform tells a site and what a site says in a chat pass one door
(`MishkaAutomation.Channels`, [ADR 0056](adr/0056-a-chat-is-heard-and-answered-through-one-door.md)).
**Built today:** the contract of a platform, the two shapes, the events, a site's accounts and the steps
that connect one, the address a platform calls, the rows and the job that tells them, the rooms an
account is seen in, and the practice chat. **Not built yet:** the sends and the settings of a room, and
the real platforms (#46 to #51). Until then `Channels.deliver/4` answers `{:error, sentence}`.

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
| `guide(account)` | `{:ok, guide}`, every word and step of the connect page (`Channels.Platform.Guide`) |
| `check(account)` | `{:ok, %{external_id:, name:, found:}}`, who the pasted secrets belong to, asked before anything is saved, or `{:error, sentence}` |
| `setup(account)`, `teardown(account)` (optional) | tells the platform where to call, `{:ok, [sentence]}` or `{:error, sentence}`; ends that |
| `render(message, account)` | the platform's payloads, a long text in parts, the buttons on the last |
| `send(payload, room, account)`, `edit(payload, room, message_id, account)` (optional) | `{:ok, id}`, `{:wait, seconds}`, `{:refused, why}`, `{:down, why}`, `{:uncertain, why}` |
| `link_hint(code, account)` | what a person does in the chat with the code that links their account |

An account and a request are plain values: a platform is tested with no database and no network
([testing-plugins.md](testing-plugins.md), "A chat platform that hears"). Their secrets, headers and
body are not in `inspect/1`.

## An account, from its first step to its end

`MishkaAutomation.ChannelAccount` is one bot account of one site. Its steps are the platform's guide:

| Step | Who does it | It is done when |
|---|---|---|
| `:ack` | the person, at the platform | they say so |
| `:fields` | the person pastes, the site asks the platform (`check/1`) | the platform knows the secrets; only then they are sealed |
| `:auto` | the site (`setup/1`) | the platform took the address |
| `:wait` | the platform | its first event (`:heard`) or its test of the address (`:handshake`) arrived |
| `:rooms` | the person adds the account to rooms | always; rooms appear by themselves |

- **Its secrets are sealed together** in its own row, those a person pasted and those the site made
  (`makes:`). They are opened for one call of the platform and never in a page, a log or a job.
- **States:** connecting, connected, paused (what arrives is kept and told when it goes on), failing,
  disconnected (its secrets are gone at once). Starting over makes new secrets.
- **A site has one account being connected on a platform**, and as many connected as it likes.

## The address

`POST /webhooks/automation_<platform>/<token>` on the site's own host, one for each account
(`MishkaAutomation.Channels.Door`). The token only finds the account. What proves a request is
`verify/2` on the raw body.

| Answer | When |
|---|---|
| 200 | kept, or nothing for this site; a repeated event counts on its row and starts nothing |
| 401 | not proven; a line says why, never what was sent |
| 404 | no such account on this site |
| 429 | more than 600 in a minute, or Automation is off for the site |

A kept event is a row (`MishkaAutomation.ChannelEvent`), told by its job on
`"automation:channel:heard"`. The job's arguments hold the row's id alone. An event's `handle` is
sealed in the row and removed once it was told. The rows are kept for the days of their account
(`keep_days`, 90), then deleted at night with their text.

Telemetry: `[:mishka_cms, :automation_channel, :arrived]` and `[…, :told]`.

## The practice chat

A development site has a chat platform with no account anywhere (`MishkaAutomation.Channels.Practice`).
Open Bots, Practice chat, Connect an account, and **Open the practice chat** in the first step: there you
make a bot, play the people who write to it, and choose how its next messages end. It signs its
requests and calls the site's own address, so everything meets the same door. A production build has none.

## The pages

| Address, under `/admin/dashboard/automation` | Page | Opens with |
|---|---|---|
| `/bots` | Bots (#38) | `automation:bots` or `automation:channels` |
| `/bots/:id` | One bot (#59) | `automation:bots` |
| `/bots/teams`, `/bots/teams/:id` | One team (#58), not begun | `automation:bots` |
| `/bots/channels/:platform` | One chat platform (#60) | `automation:channels` |
| `/bots/channels/:platform/connect` | Connect it (#61) | `automation:channels:write` |
| `/bots/channels/practice/chat` | The practice chat, in development | `automation:channels:write` |

They follow `MishkaAutomation.Topics.bots/1`. A part that is not built is drawn pale with what it waits
for (`MishkaAutomationWeb.Components.later/1`), never left out in silence. A page nobody has begun is
empty and says "Not built yet" (`MishkaAutomationWeb.Components.unbuilt_page/1`): a team, and
Telegram, Slack, Discord, GitHub and X until an extension brings one, whose own pages then stand in that place.
