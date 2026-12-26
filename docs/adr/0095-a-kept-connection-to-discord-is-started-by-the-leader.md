# 95. A kept connection to Discord is started by the leader and made safe by the row

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0056 (one door for every chat), 0057 (a bot is an account and a workflow), 0086 (last writes), issue #51

## Why

Discord sends commands and buttons to an address of the site. A mention and a direct message it tells over a WebSocket
alone, its Gateway, which the site opens and keeps. A site has several nodes, nodes restart and lines break, and
Discord takes 1,000 sign-ins a day from an application: one that passes them loses its token.

## The decision

1. **One connection for one account, one process for one connection** (`MishkaAutomation.Channels.Discord.Gateway`, a
   `:gen_statem`). It owns the wire, its heartbeat and its place in Discord's row of events. The bytes are
   `mint_web_socket`'s, behind a small contract (`MishkaAutomation.Channels.Discord.Gateway.Wire`), so a
   stand-in in this node plays Discord.
2. **The node that leads Oban's jobs keeps them.** Leading saves sign-ins; it does not decide what is true. While the lead
   changes, two connections may be open for a moment and both hear one message. The event's row is unique for its account
   (`MishkaAutomation.Channels.Door`), so it is kept once, and once is what starts a workflow or wakes a bot.
3. **It goes on where it stopped.** A line that breaks, a heartbeat without an answer, "reconnect" and every close code that
   allows it are resumed. A new session follows only when Discord took the old one back (Invalid Session, 4007, 4009), or
   when a text of over 1 MiB came, which a resume would send again.
4. **It waits between two tries:** a second at first, twice as long each time, five minutes at most, half of it by chance. A
   connection that held for a minute starts the count anew. After Invalid Session it waits at least five seconds, since
   Discord takes one new session in five.
5. **It asks before it signs in.** `GET /gateway/bot` says how many sign-ins are left. Under 100 it rests until they are full
   again. Going on with a session is no sign-in and is always tried.
6. **It ends, with the reason, when no other try can help:** a token Discord does not know (4004), too many servers for one
   connection (4011), an intent that is not allowed (4014), and what only a mistake of ours explains (4010, 4012, 4013).
7. **It asks for two intents,** the messages of servers and the direct ones. Neither is privileged: Discord gives the text of
   what mentions the bot or is written to it alone, and leaves every other text empty. `GUILDS` is left out, since it would
   send a description of every server at each sign-in, and nothing reads one.
8. **What is not for the bot is dropped unread:** another bot's message, a webhook's, and a server's message that does not
   name the bot itself. A mention of everybody or of a role is not one of the bot. A message of a thread names only
   the thread, so Discord is asked for its channel, whose rules hold there; without that answer it is not kept.
9. **A flood holds up nobody.** The socket is read one packet at a time. 20 messages of an account are kept at once,
   200 wait, and the rest are dropped and counted. The heartbeat waits for none of it.
10. **The token is opened for one frame.** It is not in the state of the process, in a log, in telemetry or in the report
    of a crash.

11. **A keeper compares and starts** (`MishkaAutomation.Channels.Sockets.Keeper`): what the accounts of every site ask for with
    what runs here, when the lead changes, when a person changes an account, and once a minute. It hears Oban's election
    as telemetry, talks to no platform and waits for no connection.
12. **Each connection writes how it stands into one row** (`MishkaAutomation.ChannelSocket`), so a page of any node reads the
    same. One that stopped is not started again until a person changes the account, which takes the row away. A token
    Discord does not know makes the account fail, as a refused message does.

13. **The session is kept, sealed, in that row**: after a sign-in, every 30 seconds while something came, and last on the way
    out. The kept place never passes a message that is still being handed on, so a node that dies has Discord tell it again,
    and the unique row makes a second telling harmless. A server that stops ends its connections while the
    repo is still up (ADR 0086), and the next leader resumes: a deploy costs no sign-in and loses no message.

## What was not chosen

- **A Discord library.** Each brings a cache of every server and its own way to answer, and the door here is one for
  every chat.
- **A lock for the whole cluster.** It would make two connections rarer, and the row would still be what makes them harmless.
- **More than one shard.** Discord asks for it at 2,500 servers. The page says so when an account gets there.
- **The privileged intent for every message's text.** A bot here is asked, it does not read along.

## Consequences

- Another platform with a kept connection starts its own process the same way, and hands on through the same door.
- A message sent while no node was up is told again only within the time Discord keeps a session.
- The page of an account says what its connection does, and every change is an event of telemetry too.
