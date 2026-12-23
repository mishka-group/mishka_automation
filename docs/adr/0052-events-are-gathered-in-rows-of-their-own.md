# 52. Events are gathered in rows of their own, and one run holds many

2026-12-23. #344, part of #143. Beside ADR 0050, which says what a start does that comes too fast.

## Why

An import that saves 5,000 products fires 5,000 events, and a workflow that listens on them started
5,000 runs, 60 a minute, for an hour and a half. The work itself is a list: one run that goes through
1,000 products is one row, one place to look, and one summary.

## The decision

1. **An option of a trigger, off until a person picks it.** "Gather events" on the event and the webhook
   trigger, with "At most" (1,000 events in one run) and "Or after" (10 seconds the first one waits).
   A template may ask for it; nothing else switches it on.
2. **Hearing is one row and nothing else** (`MishkaAutomation.GatheredEvent`): the trigger, the event's
   key, its data and when. No job, no lock, no signal and no run for an event. The unique index on the
   trigger and the key is the dedupe, so the same event again costs no second read.
3. **One job a trigger gathers them** (`MishkaAutomation.Triggers.Gather`). It takes the oldest rows up to
   "At most", starts one run with them under `input.items`, and marks the rows in the same transaction.
   A full batch is taken at once, and what is left waits for others. No job exists for an empty inbox.
4. **One run passes the gates once.** The starts a minute, the slots, the budget and the owner's rights
   are the run's, so 5,000 events count as five starts.
5. **The inbox has a limit**: ten times the site's "Starts that may wait" (50,000), and an event of more
   than 10 KB takes the room of several. Past it an event is turned away and counted, and a webhook's
   caller hears 429, as in ADR 0050.
6. **Nothing ends without a word.** Events that waited longer than "A start waits at most", and those of a
   trigger that was switched off or removed, become a run that is cancelled with its sentence and holds
   them, so a person can start it by hand. Those that waited too long are counted and told too.
7. **The run says what it holds**: how many events, and their list on its page. The Audit warns when no
   For each goes through `input.items`, and refuses a step that reads one event's field under `input.`.

## Two servers

The rows are taken under the site's start lock, so two jobs at once never put one event into two runs. A
server that dies between the start and the mark has done neither. How much room is left is asked of the
database now and then: a server hears its share (what is left, over the servers there are) before it asks
again, so together they go over the limit by no more than what a server heard since it asked. Each server
remembers the job it queued and queues no other until that one's time has come; one last look after a job
that found something catches an event another server heard in between.

## The cost, in numbers

- An event a node knows its trigger of: one statement, the insert. Before: about 28 (a job, the lock, the
  reads of its gates, a run, that run's job and a signal).
- 5,000 events: 5,000 rows, 5 runs, 5 signals.
- A For each makes a step run for each event and step, and a run makes at most 1,000. So a run takes no more
  events than it can go through (`Gather.most/3`): 997 with one step in the For each, 249 with four. The
  Audit says so when it is less than half of what "At most" asks.
- A run holds at most 10 MB of events.

## Not chosen

- Gathering in a server's memory: a restart loses what was heard, and two servers make two half batches.
- One Oban job an event with a batch worker: a job is a larger row than the event, and the queue's own
  table fills with it.
- Broadway: see ADR 0050.
