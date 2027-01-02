# 110. What people outside may start in a day is counted in memory, and past a limit no model is called

- Status: accepted
- Date: 2027-01-01
- Links: [#392](https://github.com/mishka-group/mishka_automation/issues/392), ADR 0100 (words from outside), ADR 0061 (levels and cards)

## Why

Whoever can write to a door can spend the site's money: each message may start a run, and each run may ask a model. What
the words say does not matter for that, only how many come. Automation already lowers what a run with such words may do. This is
the other half: how many may begin.

## The decision

**Free checks come first.** Before a trigger of a webhook, a form, a comment or another event of the site starts anything, it is
asked in this order: the size of the text, the same text again, the writer's number of the day, the door's money, the door's
number, the age of the account, and then the plugins on `automation:guard:check`. None of them asks a model.

**A check can only hold.** A plugin that raises, or answers anything else, holds too. Nothing a check says lifts a limit.

**Over your own number, you hear one sentence.** Too long, the same text, or over the writer's number: nothing starts, no row is
kept and no person is asked. A webhook is answered with 429, the sentence and when to come again. A writer who is
over their limit must not be able to fill a list that people read.

**Over the door's number, it waits.** A run is made and held (`held_for: :guard`), with why and until when on it. One card a day asks for
all that waits at that door. A yes lets them begin, a no ends them, and the next day they begin by themselves and count in that
day. At most one more day's number waits; what comes after is refused. A start that cannot wait (a memory run, a gathered event, a
caller who waits for the output) is refused instead.

**Money is a limit of the door.** Each call's price goes to the door that began its run. The door's money is looked at when a
start comes, so what is in flight may pass it.

**A known writer has more room, and the same mark.** A person of the site says who is known, at one door. It counts only where the door
itself proves who writes: a person who is signed in, or a webhook that checks a signature. Words of a known writer lower a
run's rights as any others do.

**Only a person's hand lifts it.** Limits, known writers, the card and "Let it begin" are refused to a run, an agent and a hub key.

**Counts live in memory and reach the database every five seconds.** Each server counts in its own table and adds up with the others
through `GuardCount`. No process stands between a message and its count. Two servers may together let in what
came in those seconds over the limit. A writer is kept as a hash of the site, never as a name.

**The table is bounded.** A door keeps 10,000 writers a day by name. Who comes after shares one count with the others like
them, so a stranger with a new name for each message fills no memory and gets no fresh limit. A day that is over is dropped whole.

**Each limit is a setting of the trigger, and the site's default holds where it is empty.** As shipped: 20 a writer, 200 for one who is known,
1,000 a door, 50,000 letters, the same text three times, no age of an account and no money limit. A webhook that checks a signature has no
number of its own as shipped, since one service sends all its calls.

## What else was weighed

- **A row for each message, as `Arrival` has.** Exact, and a query for every message, which is what a flood wants.
- **One process that counts.** Every message of the site would go through it.
- **A card for each writer over their limit.** Whoever sends much would choose what people read.
- **Reading the writer of a webhook nobody signs as proof.** Anybody can write a known name there. It counts against that name, and lifts
  nothing.

## What follows

- A new server learns the day's counts with the first message of each door: one query.
- A new secret of the host (`secret_key_base`) changes every hash, so known writers are added again.
- Money of a run that another run started by a signal is not the door's. A sub-workflow's is.
- A chat and an e-mail use the same counts once they have a door.
