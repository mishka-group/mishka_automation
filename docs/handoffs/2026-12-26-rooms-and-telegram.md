<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Rooms, sends in order, and Telegram (#48, #60, #47, #17, #87, ADR 0056)

- The branch is `feat/bots`. [../channels.md](../channels.md) says how it works, for a person and for the next platform.
- `ChannelDelivery` is the queue: `Channels.deliver/4` puts a message, `Channels.Outbox` sends the first of its room.
  Sent, waits, uncertain or not delivered; only a person sends an uncertain one again.
- `Hooks.ChatStarts` starts a workflow (`TriggerType.Chat`), and `StepType.SendMessage.Room` and `Hooks.ChatAlerts` send.
  `Trust.Gate` holds each writing step of a run a chat started.
- A platform may name its plugin (`plugin` of `Channels.Platform`): switched off for a site, its door answers busy and
  its queue waits.
- Telegram is `Channels.Telegram`, its step `Channels.Telegram.SendStep`, its stand-in
  `Channels.Practice.Telegram`. It was written from the documentation and never asked for real.
- The host makes a migration: the table of the deliveries, and new columns on the accounts, the rooms and the events.
- Next: link codes, what people of a chat may do, and a decision card in a chat (#48, #22).
- Question for the owner: in a run that a chat started, the answer to the chat waits for a person too. Should an
  answer to the room it came from go out by itself?
