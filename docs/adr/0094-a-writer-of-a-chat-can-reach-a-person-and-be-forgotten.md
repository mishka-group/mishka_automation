# 94. A writer of a chat can reach a person, and be forgotten

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0057 (a bot is an account and a workflow), 0090 (an answer goes out in the chat that asked), issues #22, #58,
  #59

## Why

A bot answers people who never saw the site's admin. They need three things that no page of the admin gives them: to know
that an AI answers, to reach a person, and to have what they wrote deleted. A model must decide none of these, because it
can be talked out of them.

## The decision

1. **The first answer says what answers.** One sentence stands over the first answer of a bot in a talk: that an AI writes
   its answers, how to reach a person, how long what is written is kept, and how to have it deleted. The caps of an answer
   are judged on the answer alone. A person's own answer does not carry it.
2. **Two things need no model** (`MishkaAutomation.Hooks.BotWords`): "Talk to a person" and "Forget me", as the whole
   message, in English or in the site's language, and as `/person` and `/forget`. They are heard before the bot is.
3. **A takeover is of one talk, not of the room.** The bot is silent for whoever asked, until a person gives the talk back or
   a day passes without a message. Others in the room are still answered, so one writer cannot silence the bot for all.
4. **Forgetting empties, a day later it deletes** (`MishkaAutomation.Bots.Forget`). In one transaction the words, the
   answers, the names and the link to an account go from every row that has them: the mailbox, the runs with their steps,
   the messages in and out, the room of a private chat. An open wake is stopped first. The emptied items stay for a day, so
   that forgetting does not start the limits of the day again.
5. **What stays has none of their words**: that a message came, when a run ended and how, what it cost, and the receipts.
   They are told so. A card that a person decided on stays as it is: it is the record of that person's decision.
6. **An extension lets go of its own** on `"automation:channel:forget"`, and may answer what the law has it keep, which is
   said to whoever asked.

## What follows

- The answer to "Forget me" goes out whatever the rule of the room says: it is the site's own sentence, not a bot's.
- What a workflow made of a message in another place, such as a record it wrote or a room it posted to, is not the
  chat's to delete. A site that builds such a workflow listens to the event.
- A backup keeps what it had, as long as the site keeps its backups.
