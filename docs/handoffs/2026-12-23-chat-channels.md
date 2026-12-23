<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# Chats: accounts, the address, the practice chat (#22, #48, #61)

The plan and its stages are in #22; `docs/channels.md` says how it works, ADR 0056 why.

## Where things are

- `resources/channel_account.ex`, `channel_room.ex`, `channel_event.ex`: a site's bot account, the
  rooms it was seen in, what was told. `__changes/channel_account_step.ex` is every step of connecting.
- `channels/door.ex` and `web/channels/door_controller.ex`: `POST /webhooks/automation_<platform>/<token>`.
  `channels/inbox.ex` tells a kept event on `"automation:channel:heard"`, in a job.
- `channels/practice/`: the practice chat. It is a plugin like any other (`hooks/practice_chat.ex`),
  registered in development and test only.
- Pages: `live/admin/dashboard/channels/` (`connect.ex`, `show.ex`, `practice.ex`), drawn with
  `web/channels/connect_parts.ex` and `parts.ex`.
- A platform's test is `MishkaAutomation.Test.PlatformCase`; what hears a chat is tested with
  `MishkaAutomation.Test.Chat` (`docs/testing-plugins.md`).

## Try it

Bots, Practice chat, Connect an account. Follow the steps; the first one opens the practice chat, where
you make a bot and write to it.

## Good to know

- What a person pastes is saved in the page's own process (`KeysForm`), never in a task or a job, and the
  page logs no event (`SecretPage`).
- A page that lists rooms in a stream reads them when the list is drawn, not before.
- A host makes three new tables: accounts, rooms and events (`mix ash.codegen`, `mix ash.migrate`).

## Next

The sends: one row a message, in order for each room, then rooms, people and the log on the channel page.
