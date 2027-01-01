# 96. A card reaches a person in their own chat, and says there only what may leave the site

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0007 (a card is its wait), 0061 (a yes belongs to the record as shown), 0090 (an answer goes out in the chat
  that asked), issues #22, #30, #46, #48

## Why

A card was answered in a chat only in a room that shows every card of the site, and only with Approve or Reject. The people a
card asks are mostly not in the admin: a card that reaches them where they are is answered sooner. But a chat is somebody
else's service, so a card in it has left the site.

## The decision

1. **A card goes to the own chat of whom it asks.** "Chat" is a place where a site sends its cards, on as the site begins. It
   reaches the people the bell reaches (`Decisions.Notices.people/2`), those who linked their account and wrote to the bot
   alone. A room of several people is never somebody's own chat.
2. **It is on because the person linked the account themself**, and the link step says it in one line. It can be turned off by
   the person (their settings, or `/cards off` in the chat), by a workflow for its cards (`cards_in_chat`), and by the site
   for everybody (`automation.cards.channels`).
3. **It says what is asked, what happens after a yes, and how the text begins.** Each piece is looked at first
   (`Channels.CardWords`): one with a key, an email address, a phone number or a link that leaves the site is left out, and
   the card says that the rest is in the admin. A draft in HTML is its first plain words. What a call would send, the proof and
   the look of a card are never in it. The same holds in a room that shows all cards.
   The card of a call through the MCP hub is about a record (ADR 0061, point 7): only the own chat of the person it acts
   as, or was given to, says the record's words and which key or sign-in asks; any other chat says that an agent asks, and
   about what kind of record. One about something only that person may read is in no other chat at all.
4. **Who counts did not change.** The person a card was sent to, and in a room whoever may answer it, with the rights they
   have at the press. The yes is to the step that asks, as far as the chat's card says it: a card that lists what the steps
   after it change (ADR 0061, point 6) does not list it in a chat, so a yes given there lets none of them run, and each
   asks with its own card. A risky action, a higher level or cap, a hub call and a form of more than one field stay in the admin.
5. **A button that wants words gets them in one of two ways.** A platform with forms opens one, and the words come with the
   press. Elsewhere the bot asks, and only what the same person answers to that very message, or in the thread of the card,
   within an hour is taken. Nothing else they write is ever read as an answer. "Reject" always wants a reason, as in the
   admin.
6. **A message is never older than its card.** `ChannelCard.version` is what the message shows. When the card asks something
   else, the message is written anew with new buttons, so an old button answers nothing. When the card ended, wherever, its
   buttons go and one line says who answered. A late press gets that line.
7. **The chat listens, it is not called.** Cards reach it on `"automation:decision:changed"`, which now also tells `:changed`,
   `:given` and `:reminded`. A chat that fails keeps no run from going on, and another extension can show cards the same way.

## What follows

- A site where nobody is linked pays one query for a card, and one with the place turned off pays none.
- A short text with an email address of the site itself is left out too. The person opens the admin, one press away.
- A name of a person in a title is not known to be one. Who writes cards about people turns the workflow's switch off.
- What a person typed as a reason is kept in the log of the chat as long as its other texts are.
