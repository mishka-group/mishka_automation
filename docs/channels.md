# Chats: how a platform joins Automation

What a chat platform tells a site and what a site says in a chat pass one door
(`MishkaAutomation.Channels`, [ADR 0056](adr/0056-a-chat-is-heard-and-answered-through-one-door.md)).
**Built today:** the contract of a platform, the two shapes, the events, a site's accounts and the steps
that connect one, the address a platform calls, the rows and the job that tells them, the rooms an
account is seen in, the queue of each room, a workflow that starts from a chat message, a step and an
alert that write to a room, linked people, decision cards in a chat, the page of a platform, Telegram,
Slack, and the practice chat. **Not built yet:** bots that hear a room, and Discord (#50, #51).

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
| `send(payload, room, account)`, `edit(payload, room, message_id, account)` (optional) | `{:ok, id}`, `{:wait, seconds}`, `{:refused, why}`, `{:denied, why}`, `{:down, why}`, `{:uncertain, why}` |
| `named({:room \| :person, id}, account)`, optional | `{:ok, name}` or `:unknown`, when its events carry ids alone; asked once in 7 days for one id (`Channels.Names`) |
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

## What a site says: the queue of a room

`Channels.deliver(site_id, room_id, message, key)` puts a row (`MishkaAutomation.ChannelDelivery`) in the
queue of the room and answers its id. The same key in the same room is the same message. A job sends
the first unfinished row of the room, then starts the next one (`MishkaAutomation.Channels.Outbox`).

| The chat answers | The row | Then |
|---|---|---|
| it took every part | `sent` | the next row |
| `{:wait, seconds}` | `queued`, not before that time | it is sent then, and the room waits behind it |
| `{:down, why}` | `queued`, with a growing pause | `failed` after 24 hours |
| `{:denied, why}` | `queued`, with a growing pause | the third in a row makes the account `failing`, and nothing is sent until a person turns it on |
| `{:refused, why}` | `failed` | the next row |
| `{:uncertain, why}`, or the server stopped meanwhile | `uncertain` | never sent again by itself; the next row |

- A paused account and a held room keep their rows, and send them at once when they go on.
- A person sends a `failed` or `uncertain` row again from the page of the platform.
- A long text goes in parts. The ids of the parts a chat took are kept, so a second try goes on with
  the next part.
- The rows go at night with the days of their account. Telemetry: `[:mishka_cms, :automation_channel, :delivery]`.

## A workflow and a chat

- **"A chat message" starts a workflow** (`MishkaAutomation.TriggerType.Chat`): a room, or every room of an
  account, and the words the message begins with. The run reads `{{input.text}}`, what came after the
  first words (`{{input.rest}}`) and who wrote (`{{input.from}}`). A room that hears "only what is meant for it" starts nothing with its other messages.
- **A run that a chat started asks a person before every step that writes**, whatever the level of the
  workflow is (`MishkaAutomation.Trust.Gate.at/3`): what a chat says is a stranger's text. The one exception is an
  answer in the same chat, below.
- **It reads for whoever wrote** (`MishkaAutomation.Channels.Asker`): agent steps and Knowledge give a guest, and anybody in
  a room others read, what a signed-out visitor may read, and a linked person in a private chat what they may read
  themselves.
- **"Send a message to a channel" takes a room**, or "The chat that started the run"
  (`MishkaAutomation.StepType.SendMessage.Room`). Its key is the step's, so a repeat sends nothing twice.
- **An alert goes to a room** (`MishkaAutomation.Hooks.ChatAlerts`), once for each time it is raised.

Who takes a message is asked in this order on `"automation:channel:heard"`: 10 a link code or a card
(`Hooks.ChatPeople`), 30 a workflow (`Hooks.ChatStarts`), 50 a bot. The first that takes it ends the question.

## An answer in the chat that asked

"Send a message to a channel" with "The chat that started the run" goes out with nobody asked, from level 2 on
([ADR 0090](adr/0090-an-answer-goes-out-in-the-chat-that-asked.md), `MishkaAutomation.Channels.Reply`). It is held to
these, and otherwise waits on a card that says why:

| Rule of the account | What it holds | Begins as |
|---|---|---|
| `reply` | Runs alone, Asks first, Never. A room may be stricter, never looser | Runs alone, and Asks first in a channel |
| `a_writer`, `a_room` | how much one person and one room start in a day. Over it nothing starts, and the chat hears so once | 20 and 200 |
| `a_run` | how many answers of one run ask nobody | 3 |
| `letters` | the longest answer, one message of the platform at most | 4,000 |
| `links` | the site's own hosts only, or any | the site's |

An answer with a button waits, and so does one made after a step that read more than whoever asked may read
(`Asker.read_more?/2`). A name in an answer calls nobody. A plugin on `"automation:channel:reply"` may hold an answer or
have nothing said, never loosen it.

**Where a held answer is seen:** in "Messages, as they pass" on the page of the platform, as a line that says for whom it
waits and opens its card, with every other step of such a run that waits for a person (`MishkaAutomation.Channels.Held`).
Whoever may read the chat sees that it waits. What it says is on its card, for who may see the decisions.

**A bot's answer:** `Reply.way(room, %{text: text}, %{writer: writer})`, with the account of the room loaded, answers
`:alone`, `{:ask, why}` or `{:never, why}`.

**Who lives in a room** is a team of bots or one bot of the site (`team_id`, `bot_id` of `MishkaAutomation.ChannelRoom`,
never both), picked in the form of the room. With neither, its plain messages reach workflows only.

## Who somebody in a chat is

Everybody is a guest until they link their account of the site (`MishkaAutomation.Channels.People`):

1. "Make a link code" on the page of the platform makes a code for one person, for one use, and until
   15 minutes, an hour or a day later. It is shown once; the site keeps its hash.
2. The person sends it to the bot in a private chat, as `/link CODE`, with Telegram's own link, or in
   Slack alone, since Slack takes a text that begins with a slash for itself.
3. From then on `from.user_id` of what they write is their id, and what they ask is asked as them, with
   the rights they have at that moment. They hear of the link in the bell.

- Everybody makes a code for themselves. A code for another takes "Chats, change", and is refused for a
  person who may do more on the site than its maker, since whoever holds it acts as that person.
- A code typed in a group is burned, with its command or among other words. A wrong, a used and an ended code are answered alike, and after five
  tries in an hour none is taken.
- An admin or the person themselves ends a link with "Unlink". The people of an account that was
  disconnected are forgotten after 30 days.

**The rules of an account** (`MishkaAutomation.Channels.Rules`, "Who can do what here"):

| Rule | Who | Begins as |
|---|---|---|
| Start a workflow with a message | everyone, linked people, linked editors (who may change that workflow), nobody | linked editors |
| Answer a decision card | linked people, nobody | linked people |

How an answer goes out has its own rules, above. A room's own rule may be stricter than its account's, never looser. Who may not start a workflow is
told so once an hour.

## A decision card in a chat

A room with "Show the decision cards of this site here" gets each card that waits (`Channels.Cards`):

- **With buttons:** an approval, a public change and an outside action. A linked person who may answer it
  in the admin answers it there, and nobody else.
- **With a link to the admin alone:** a risky action, any risk class, a card with fields, a higher level
  or cap, a call through the MCP hub, an extension's card.
- **Never:** the card of a sandbox try, a note that asks to be shared, an alert's.

Everybody in the room reads what a card says, so only somebody who reads every decision card of the site
turns this on.

A button's code counts for its own message in its own room. The answer is the card's own `:answer` as that
person, so it is taken once, however often a button is pressed. When the card ends, wherever, its message
says how and loses its buttons (`Channels.change/5`). Another extension follows the cards on
`"automation:decision:changed"`. Telemetry: `[:mishka_cms, :automation_channel, :code]` and `[…, :card]`.

## Telegram

`MishkaAutomation.Channels.Telegram` is the first real platform (#47), and a plugin a site can switch off
under Settings, Plugins. It is written from the documentation of the Bot API 10.5. **Its samples in the
tests are from the docs, not recorded.**

| | |
|---|---|
| Proof | the secret the site gave with `setWebhook`, in the header `x-telegram-bot-api-secret-token`; Telegram signs no body |
| It hears | "What is meant for it": private messages, commands, answers to it. "Every message of its groups" needs the privacy mode off at BotFather, and the check says when it is not |
| It writes | HTML from the five marks of a message (`MishkaAutomation.Channels.Marks`), 4096 of Telegram's letters in one part, buttons in rows of two |
| One person alone | a notice on their press, or an ephemeral message in a group |
| Order | one message a second in a room; a 429 waits what Telegram says |
| Repeats | no key on a send, so a cut connection is `uncertain` and is not sent again by itself |

- Its step "Send a Telegram message" (`telegram.send_message`) adds one button that opens a page. The
  steps for every chat are enough for the rest.
- **Switched off** (`mishka_automation_telegram`): a request is asked to come again, what a site says waits
  in its queue, and a workflow with its step shows a missing step type.
- **With no account:** the practice chat plays Telegram. "Make a bot of Telegram's" gives a token that works
  on Connect Telegram, with its privacy mode (`MishkaAutomation.Channels.Practice.Telegram`).

## Slack

`MishkaAutomation.Channels.Slack` (#49) is a plugin of the same kind. **It is written from Slack's
documentation of December 2026; its samples in the tests are from there, not recorded.**

| | |
|---|---|
| Way in | the account's web address, for events and for buttons. Not Socket Mode: that keeps a connection open for each site and needs one more token with more rights, and any host that serves a site can take a request |
| Proof | `X-Slack-Signature`, an HMAC of the version, the time and the raw body with the app's signing secret; older than 5 minutes is refused |
| It hears | a mention in a channel, a direct message, a button. It never asks for a scope that reads what is not meant for it, and the check says when an app has one |
| It writes | Slack's marks from the five of a message, with `&`, `<` and `>` escaped and blocks sent `verbatim`, so no text calls a whole channel; the buttons in the last part |
| Where it answers | in the thread of the message that asked; in a direct message only when that one was in a thread |
| One person alone | an ephemeral message, in a direct message a usual one |
| Names | its events carry ids, so a room and a person are asked for once (`named/2`) |
| Order | one message a second in a channel; a 429 waits what Slack says |
| Repeats | Slack tries an event three times in about six minutes, each with the same id. What it told a site that was away longer is lost |

- **An app is made from a manifest** that the first step of Connect Slack writes, with the address and the
  scopes in it. Slack tests the address after its signing secret is saved here: that test is signed too.
- **A command is written after the bot's name**, as `@bot /ask when do you open?`. A slash alone is Slack's.
- **Disconnecting** forgets the token here. The app stays in the workspace until a person removes it there.
- Its step is "Send a Slack message" (`slack.send_message`), and its plugin `mishka_automation_slack`. Both
  steps are one, `MishkaAutomation.Channels.PostStep`, which another platform uses too.
- **With no account:** the practice chat plays Slack. "Make an app of Slack's" takes the manifest, and gives a
  token, a signing secret and the test of the address (`MishkaAutomation.Channels.Practice.Slack`).

**Mastodon needs no platform** (#87): the template "Share a published post on Mastodon" posts through a
connection of the site, and Mastodon honours the step's key, so it is posted once.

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
Discord, GitHub and X until an extension brings one, whose own pages then stand in that place.
