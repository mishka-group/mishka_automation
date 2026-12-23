# 56. A chat is heard and answered through one door

2026-12-23. #22, #38, #48, #58 to #61.

## Why

People reach a site's bots, workflows and decision cards from Telegram, Slack, Discord and what comes
after them. Each platform has its own words, limits, proofs and ways to fail. A bot that knows Telegram,
or a platform that knows what a decision card is, would tie each new platform to every part, and each
part would check a stranger's request its own way. Two people build the platforms and the bots at the
same time, so what stands between them is decided first.

## The decision

1. **A platform is a plugin** (`MishkaAutomation.Channels.Platform`) on `"automation:channel:platforms"`,
   the `:platforms` kind of `MishkaAutomation.Plugins`. It speaks the platform's words and nothing else:
   it keeps no row, starts no process, and knows no workflow and no bot. The rows, the door, the order,
   the tries and the pauses are Automation's, once for all. Automation's own platforms come the same way,
   from a folder of their own, so its list of core platforms is empty.
2. **Two shapes are all that passes**: `Channels.Heard`, what a platform told, and `Channels.Message`,
   what a site says. Neither has a field for one platform's own data.
3. **Hearing is an event**, `"automation:channel:heard"`, told by a job once the row is kept. The first
   hook that takes it says so in `outcome`; the next ones leave it alone. A bot's mailbox, a workflow's
   trigger and a card's button are hooks of the same rank, and an extension's too.
4. **Saying is one call**, `Channels.deliver(site_id, room_id, message, key)`. The room says which
   account and platform it is; `key` makes a repeated call the same message.
5. **A request is nobody's until it is proven.** `verify/2` gets the raw body and the headers, never an
   address, and compares in constant time (`Channels.Proof`). An account without a secret refuses all.
6. **A button carries a name, never a right.** Its action is at most 64 bytes, and what a press may do
   is decided when it comes back, for the platform's person and message that `Heard` names.
7. **A send says how it ended**: arrived, wait, refused, down, or uncertain. What is uncertain is never
   sent again by itself, since no platform of the first three takes a key on a send.
8. **One live topic**, `automation:<site>:bots`, for the five pages (#76): what changed is the event's
   name, the record its data.
9. **An account keeps its own secrets**, all of them sealed together in its row
   (`MishkaAutomation.ChannelAccount`), and is no connection of Settings: a connection is one key a
   workflow may name, while these are made, checked and renewed as one, and only the platform reads them.
10. **Every platform is connected on the same page.** It brings a guide (`Channels.Platform.Guide`): its
    steps, its fields and its words. Pasted secrets are saved only once the platform says whose they are.

## Why not `"automation:channels"`

That event lists the chat channels Settings shows, as plain maps with a connection each, and a site
admin's own no-code channels are among them. It says what can be sent to and nothing of who may be
believed. The platforms get their own kind, with a contract that is checked when it compiles. A
connected account becomes a line of Settings through the old event, so an alert finds it there.

## Consequences

- A new platform changes no bot, no workflow and no page. The proof is the stand-in, which registers as
  any other.
- What is told twice is told twice: a hook does its work once for one `{account_id, event_id}`.
- Text, links and buttons only. A file needs a field here, and with it a decision on who may read it.
- `Heard`, `Message`, the callbacks, the routes, the menu and the topic are shared: whoever changes one
  tells the others first.
