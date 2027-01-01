# 90. An answer goes out by itself in the chat that asked

- Status: accepted
- Date: 2026-12-26
- Links: ADR 0056 (one door for every chat), 0057 (a bot is an account and a workflow), 0088 (the run holds a bot's
  tools), issues #22, #48, #60

## Why

A run that a chat message started asked a person before every step that writes, and an answer is one. So somebody who
asked when the shop opens waited for a person to press a button, at every level of the workflow.

What a chat says is a stranger's text, though. It can make a model say something wrong, and it must not make it say
something the site keeps to itself, or write anywhere else. Such a run also acted as its workflow's owner, so an agent
step read for a guest what the owner may read.

## The decision

1. **An answer is the run's answer, not a post.** The step "Send a message to a channel" with "The chat that started the
   run" goes out with nobody asked when all of this holds (`MishkaAutomation.Channels.Reply`):
   - the workflow is at level 2 or higher;
   - the rule `reply` of the account is "Runs alone", and its room is not stricter. "Asks first" waits for a person, and
     "Never" says nothing and lets the run go on. A channel, which many read, asks first until its room says otherwise;
   - it is text in one message, with no button, no longer than the rule says;
   - its links lead to the site's own hosts, unless the rule says any;
   - it was made from nothing that whoever asked may not read;
   - it was made from no other words from outside the site than the message that asked (ADR 0100), such as a page a step
     fetched or what an outside server's tool answered. A bot's answer is held to the same;
   - the run answered fewer than three times by itself.
2. **Everything else a chat starts still asks** (`MishkaAutomation.Trust.Gate.at/3` is as it was): another room, another
   person, every tool, a risk class, and a step whose author wants a person to look before.
3. **The run reads for whoever asked** (`MishkaAutomation.Channels.Asker`). A guest, and anybody in a room others read,
   gets what a signed-out visitor gets, in agent steps and in Knowledge. A linked person in a private chat gets what they
   may read themselves, with the tools the workflow's owner may use too, so no author reads through who asks. What the
   run keeps, it keeps as its owner.
4. **What a step's author chose to read still reads as the owner,** and then the answer asks: "Use a CMS tool" with a tool
   whoever asked may not use, a file of Knowledge for a guest, another workflow, a coding agent, a team of bots, a script with
   another extension's functions, and any step of another extension that looks something up.
5. **A day has an end.** 20 starts for one person and 200 for one room, counted before anything runs. Over it nothing starts,
   no model is asked, and the chat hears one fixed sentence once that day.
6. **An answer calls nobody.** A name in it is text (`calls: :nobody` of `MishkaAutomation.Channels.Message`), and no
   platform lets a text call everybody of a room.
7. **A plugin may hold an answer, never loosen one** (`"automation:channel:reply"`). One that fails has it wait.
8. **The rules are a person's:** "Chats, change" on that site, or a master. Whoever edits a workflow can only be stricter,
   with "a person looks before" on the step. An agent through the hub changes none of them.

9. **An answer that waits is in the log of its chat,** with whom it waits for, since that is where a person looks when
   nobody was answered. Its text and its reason are on the card.

## What was not chosen

- **A yes for each answer, or for each workflow.** The level is that yes: a person raised it.
- **A model that checks each answer, or a list of words.** A plugin can bring either.
- **The answer as a tool of the agent.** The agent writes text and the workflow sends it, so no text of a stranger picks
  where it goes. A guest's wake or run has no tool that writes, whatever its instructions say.
- **A level for each room, and a "staff only" room** where a linked person has their own reach in a group. Later.

## Consequences

- A bot asks the same module before it answers in a chat.
- A person whose reading rights end while a run goes on is read for with what they may at that step.
- What an "HTTP request" reads with a connection's key is its author's to decide: no rule can see whose it is.
- A run a person starts again by hand is that person's, and follows its level.
