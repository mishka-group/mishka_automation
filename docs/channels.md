# Chats: how a platform joins Automation

What a chat platform tells a site and what a site says in a chat pass one door
(`MishkaAutomation.Channels`, [ADR 0056](adr/0056-a-chat-is-heard-and-answered-through-one-door.md)).
**Built today:** the contract of a platform, the two shapes, the events, a site's accounts and the steps
that connect one, the address a platform calls, the rows and the job that tells them, the rooms an
account is seen in, the queue of each room, a workflow that starts from a chat message, a step and an
alert that write to a room, linked people, decision cards in a chat, bots that hear a room, the page of a
platform, Telegram, Slack, Discord, and the practice chat.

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
| `listen(account, link)`, optional | the child spec of the connection the site keeps for the account ("A kept connection") |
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
(`keep_days`, 90, set on the page of the chat from 1 to 365), then deleted at night with their text. What a bot was asked
there and is done with is emptied the same night, and its item deleted a day later, 90 days after it ended at the latest.

Telemetry: `[:mishka_cms, :automation_channel, :arrived]` and `[…, :told]`.

## A kept connection

A platform that tells some things over a connection alone has a way with `listens: :socket` in its guide, and answers
`listen/2` with the child spec of a process that owns its socket (`MishkaAutomation.Channels.Sockets`,
[ADR 0095](adr/0095-a-kept-connection-to-discord-is-started-by-the-leader.md)). What it hears goes through the same
door as a request, `Door.take/3`, so the row, the rules of the room and the once are the same.

| When | The connection |
|---|---|
| an account is connected and listens in such a way | is started, on the node that leads Oban's jobs |
| it is paused | stays: what arrives is kept and told later |
| it listens in another way, or is disconnected | is closed at once, for good |
| its plugin or Automation is switched off for the site | is closed within a minute, and comes back within one |
| another node leads | is left to that node |
| no other try can help | stops with its reason, until a person changes the account or presses "Try again" on its page |

How it stands is one row (`MishkaAutomation.ChannelSocket`), and the page of the platform says it in a sentence. The row also
keeps, sealed, where the connection would go on. A node that stops (`MishkaAutomation.LastWrites`) or leads no more
closes its connections, waits for what they are handing on and writes that place; the next leader goes on from it, and the
platform tells what came in between. What it tells twice is kept once.

Telemetry: `[:mishka_cms, :automation_channel, :socket]` at each change of one connection, `[…, :sockets]` when a node compared
what should be there with what is, and `[…, :socket_dropped]` for a message that a flood left no room for.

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
  workflow is (`MishkaAutomation.Trust.Gate.at/3`): what a chat says is a stranger's text, and it carries the mark of words
  from outside (`MishkaAutomation.Guard.Words`). The one exception is an
  answer in the same chat, below.
- **It reads for whoever wrote** (`MishkaAutomation.Channels.Asker`): agent steps and Knowledge give a guest, and anybody in
  a room others read, what a signed-out visitor may read, and a linked person in a private chat what they may read
  themselves.
- **"Send a message to a channel" takes a room**, or "The chat that started the run"
  (`MishkaAutomation.StepType.SendMessage.Room`). Its key is the step's, so a repeat sends nothing twice.
- **An alert goes to a room** (`MishkaAutomation.Hooks.ChatAlerts`), once for each time it is raised.

Who takes a message is asked in this order on `"automation:channel:heard"`: 10 a link code or a card
(`Hooks.ChatPeople`), 20 who asks for a person or to be forgotten (`Hooks.BotWords`), 25 a "keep" for the notes (`Hooks.ChatKeeps`), 30 a workflow (`Hooks.ChatStarts`), 50 a bot. The first that takes it ends the question.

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

1. "Make a link code" on the page of the platform makes a code for one person, or for whoever has it, for one use unless you say
   more, and until 15 minutes, an hour or a day later. It is shown once; the site keeps its hash. The code of one person can go
   to the email of their account instead, through the site's own mail.
2. The person sends it to the bot in a private chat, as `/link CODE`, with Telegram's own link, or in
   Slack alone, since Slack takes a text that begins with a slash for itself. On Discord `/link` works on
   the server too: nobody else sees what is typed with it (`alone?` of `MishkaAutomation.Channels.Heard`).
3. From then on `from.user_id` of what they write is their id, and what they ask is asked as them, with
   the rights they have at that moment. They hear of the link in the bell, and in the chat that their decision cards arrive there too.

- Everybody makes a code for themselves. A code for another takes "Chats, change", and is refused for a
  person who may do more on the site than its maker, since whoever holds it acts as that person.
- **A code for whoever has it links nobody by itself.** Sent to the bot, it is answered with the page `/automation/link` of
  the site. There a signed-in person types it and gets a code of their own for 15 minutes, which they send to the bot. So
  each person proves both accounts, and an address that is passed around links nobody to a stranger's chat.
- "Codes that wait" lists the codes that still work, with for whom, by whom, how often and until when, and ends one at
  once. A person sees and ends their own.
- A code typed in a group is burned, with its command or among other words. A wrong, a used and an ended code are answered alike, and after five
  tries in an hour none is taken.
- An admin or the person themselves ends a link with "Unlink". The people of an account that was
  disconnected are forgotten after 30 days.

**The rules of an account** (`MishkaAutomation.Channels.Rules`, "Who can do what here"):

| Rule | Who | Begins as |
|---|---|---|
| Write to a bot or a team (`ask`) | everyone, linked people, a role there, linked editors, nobody | everyone |
| Start a workflow with a message (`work`), and give a bot work | the same | linked editors |
| Answer a decision card | linked people, nobody | linked people |

**"A role there"** goes by the roles somebody has on the server of the chat, which only Discord tells so far
(`c:MishkaAutomation.Channels.Platform.roles/1`). They come with the message, so nothing is asked then. The roles that
count (`roles`) are picked on the page from the ones the server has now, and hold for the account and its rooms. A role
lets a guest in too, who stays a guest. In a private chat nobody has a role, and one that was deleted on the server is
of nobody. An account and a room that name different rules hold whoever asks to both.

`/person` and `/forget` are open to everybody, whatever `ask` says.

How an answer goes out has its own rules, above. A room's own rule may be stricter than its account's, never looser. Who may not start a workflow is
told so once an hour.

## A decision card in a chat

A card arrives in two ways ([ADR 0096](adr/0096-a-card-reaches-a-person-in-their-own-chat.md), `Channels.Cards`):

- **In the own chat of each person it asks**, once they linked their account and wrote to the bot alone. Only they answer it
  there. It is on as a site begins, and is turned off by the site ("Send cards to" on Decisions), by a workflow for its cards
  ("Send its cards to people's own chats") and by the person ("Decision cards for me in my own chat" in their settings, or
  `/cards off` in the chat, `cards off` in Slack). A reminder, and the word that a card was given to them, stand under the card
  that is there. Somebody many cards wait for is reminded once, of one of them, as at the bell.
- **In a room with "Show the decision cards of this site here"**. Everybody in it reads what a card says, so only somebody
  who reads every decision card of the site turns this on.

| Card | Buttons (`Channels.CardButtons`) |
|---|---|
| an approval, a public change, an outside action | Approve, Reject, and Ask for changes where it may be sent back |
| a question of one choice (at most 8), or of yes and no | one for each, and Reject |
| a question of one other field | Answer, and Reject |
| a risky action, any risk class, a form of more fields, a higher level or cap, a call through the MCP hub, an extension's | a link to the admin alone |
| of a sandbox try, a note that asks to be shared, an alert's | in no chat |

**What it says** (`Channels.CardWords`): what is asked, what runs after a yes, and how its text begins, as plain words. A
piece with a key, an email address, a phone number or a link that leaves the site is left out, and the card says that the
rest is in the admin. The card of a call through the MCP hub says its record's words only in the own chat of the person it
acts as, or was given to, and its title names the key or sign-in that asks, as the bell does; any other chat reads that
an agent asks, and about what kind of record. One about something only that person may read, such as a note in their own
notebook, is in no other chat at all.

**Reject, Ask for changes and Answer want words** (`Channels.CardPress`). Discord opens a form. Elsewhere the bot asks, and
the person answers that very message, or in Slack the thread of the card, within an hour. In a channel of Slack they name
the bot, since it hears nothing else there.

A button's code counts for its own message in its own room. The answer is the card's own `:answer` as that
person, so it is taken once, however often a button is pressed. When the card ends, wherever, its message
says how and loses its buttons (`Channels.change/5`), and a late press is told who answered. When it asks something else, its
message is written anew with new buttons. Another extension follows the cards on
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

## Discord

`MishkaAutomation.Channels.Discord` (#50) is a plugin of the same kind. **It is written from Discord's
documentation of December 2026, version 10 of its HTTP API; its samples in the tests are from there, not
recorded.**

| | |
|---|---|
| Way in | the account's web address, for commands and buttons. Mentions, answers and direct messages come over one connection this site keeps open, for an account that chose them ("A kept connection") |
| Proof | `X-Signature-Ed25519` over the time and the raw body, with the public key of the application; older than 5 minutes is refused. Discord sends wrong signatures on purpose, and removes an address that takes one |
| It hears | `/ask`, `/link`, `/cards`, `/person` and `/forget`, in a channel or in the direct chat with the bot, "Give to the team" in the menu of a message, a button. Discord sends nothing else over HTTP; over the kept connection also a mention, an answer to one of its messages, and a direct message |
| At once | Discord waits three seconds, so the door says something first (`answer/2`): the question of an `/ask` for the whole room, a word to its writer alone for the others, and nothing for a button |
| It writes | Discord's Markdown from the five marks of a message, every other sign escaped, and `allowed_mentions` empty, so no text calls anybody; the buttons in the last part, five in a row |
| Where it answers | in the channel or thread of the command; under the message that was given. A thread belongs to its channel, so the rules of the channel hold in it |
| One person alone | by the token of what they did, for 15 minutes. After that, or with no such token, Discord has no way to show a message to one person: the first is not delivered, the second is a usual message |
| Order | one message a second in a channel; a 429 waits what Discord says |
| Refusals | a 401 is the token's, and three in a row stop the account. A 403 is one channel's, where the bot may not write, and stops that message alone |
| Repeats | Discord tries an interaction once: what it told a site that was away is lost, and its writer sees that it failed |

- **An application is made by hand** in the Developer Portal, and three values are pasted: its id, its public
  key and the token of its bot. The first two are no secrets. The check says when they are of two applications,
  and when it asks for a privileged intent it does not need.
- **Its commands are written by this site** when the values are saved, all of them at once, so an application
  that has commands of its own loses them: give the site one of its own. Disconnecting takes them away.
- **The invite link asks for three rights:** to see channels, to send messages and to send them in threads.
- **`/ask` with what looks like a link code is not repeated to the room.**
- **An application that was connected before a command was added learns it when it is connected again.**
- **Its kept connection** (`MishkaAutomation.Channels.Discord.Gateway`) asks for no privileged intent, so Discord gives it only the
  text of what names the bot or is written to it alone. A mention of everybody or of a role is not one of the bot. It
  goes on with its session after a break, which costs no sign-in, and rests when few of the day's 1,000 sign-ins are left.
- Its step is "Send a Discord message" (`discord.send_message`), and its plugin `mishka_automation_discord`.
- **With no account:** the practice chat plays Discord. "Make an application of Discord's" gives the three
  values, tests the address as Discord does, and has "Give to the team" under each message
  (`MishkaAutomation.Channels.Practice.Discord`).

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
| `/bots/teams`, `/bots/teams/:id` | One team (#58) | `automation:bots` |
| `/bots/channels/:platform` | One chat platform (#60) | `automation:channels` |
| `/bots/channels/:platform/connect` | Connect it (#61) | `automation:channels:write` |
| `/bots/channels/practice/chat` | The practice chat, in development | `automation:channels:write` |

They follow `MishkaAutomation.Topics.bots/1`. A part that is not built is drawn pale with what it waits
for (`MishkaAutomationWeb.Components.later/1`), never left out in silence. A page nobody has begun is
empty and says "Not built yet" (`MishkaAutomationWeb.Components.unbuilt_page/1`): GitHub and X until an
extension brings one, whose own pages then stand in that place.
