<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Rooms, sends in order, Telegram, Slack, linked people and cards (#48, #60, #47, #49, #17, #22, #87, ADR 0056)

- The branch is `feat/bots`. [../channels.md](../channels.md) says how it works, for a person and for the next platform.
- `ChannelDelivery` is the queue: `Channels.deliver/4` puts a message, `Channels.Outbox` sends the first of its room.
  Sent, waits, uncertain or not delivered; only a person sends an uncertain one again.
- `Hooks.ChatStarts` starts a workflow (`TriggerType.Chat`), and `StepType.SendMessage.Room` and `Hooks.ChatAlerts` send.
  `Trust.Gate` holds each writing step of a run a chat started.
- A platform may name its plugin (`plugin` of `Channels.Platform`): switched off for a site, its door answers busy and
  its queue waits.
- Telegram is `Channels.Telegram`, its step `Channels.Telegram.SendStep`, its stand-in
  `Channels.Practice.Telegram`. It was written from the documentation and never asked for real.
- Slack is `Channels.Slack`, on its web address, with its stand-in `Channels.Practice.Slack` and its step on the shared
  `Channels.PostStep`. Its events carry ids: `Channels.Names` asks a platform for a name once in 7 days (`named/2`).
  What was heard keeps its `thread`, and "The chat that started the run" answers in it.
- Who somebody in a chat is: `Channels.People`, with the tables of `ChannelIdentity` and `ChannelLinkCode`. What they may
  ask is `Channels.Rules` on the account, stricter on a room. `Hooks.ChatPeople` hears codes and buttons first.
- A decision card in a chat is `Channels.Cards`. `CountCards` tells `"automation:decision:changed"` after the commit, and
  `Hooks.ChatCards` follows it. An answer is the card's own `:answer` as the linked person.
- The host makes a migration: the tables of the deliveries, the linked people, the codes and the cards, and new
  columns on the accounts, the rooms and the events.
- An answer to the chat that asked goes out by itself inside its rules
  ([ADR 0090](../adr/0090-an-answer-goes-out-in-the-chat-that-asked.md)): `Channels.Reply` decides, `Engine.Walk` asks it,
  `Channels.Asker` says whom such a run reads for, and `Channels.Held` puts what waits for a person in the chat's log.
- A room has the team or the one bot that lives there (`team_id`, `bot_id` of `ChannelRoom`). Nothing reads them yet.
- Next: bots that hear a room (#47): they call `Channels.Reply.way/3` before they answer. Then Discord (#50).
