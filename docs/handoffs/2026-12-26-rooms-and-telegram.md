<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Rooms, sends in order, Telegram, linked people and cards (#48, #60, #47, #17, #22, #87, ADR 0056)

- The branch is `feat/bots`. [../channels.md](../channels.md) says how it works, for a person and for the next platform.
- `ChannelDelivery` is the queue: `Channels.deliver/4` puts a message, `Channels.Outbox` sends the first of its room.
  Sent, waits, uncertain or not delivered; only a person sends an uncertain one again.
- `Hooks.ChatStarts` starts a workflow (`TriggerType.Chat`), and `StepType.SendMessage.Room` and `Hooks.ChatAlerts` send.
  `Trust.Gate` holds each writing step of a run a chat started.
- A platform may name its plugin (`plugin` of `Channels.Platform`): switched off for a site, its door answers busy and
  its queue waits.
- Telegram is `Channels.Telegram`, its step `Channels.Telegram.SendStep`, its stand-in
  `Channels.Practice.Telegram`. It was written from the documentation and never asked for real.
- Who somebody in a chat is: `Channels.People`, with the tables of `ChannelIdentity` and `ChannelLinkCode`. What they may
  ask is `Channels.Rules` on the account, stricter on a room. `Hooks.ChatPeople` hears codes and buttons first.
- A decision card in a chat is `Channels.Cards`. `CountCards` tells `"automation:decision:changed"` after the commit, and
  `Hooks.ChatCards` follows it. An answer is the card's own `:answer` as the linked person.
- The host makes a migration: the tables of the deliveries, the linked people, the codes and the cards, and new
  columns on the accounts, the rooms and the events.
- Next: teams in a room (#58), then Slack and Discord (#49, #50).
- Question for the owner: in a run that a chat started, the answer to the chat waits for a person too. Should an
  answer to the room it came from go out by itself?
