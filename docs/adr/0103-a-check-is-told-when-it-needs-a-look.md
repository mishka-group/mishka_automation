# 103. A check is told when it needs a look

- Status: accepted
- Date: 2027-01-01
- Links: [#420](https://github.com/mishka-group/mishka_automation/issues/420), ADR 0069 (packs), ADR 0102 (the page)

## Why

A lesson, a prompt and a model are tried and compared before they change anything. A check was not: one that people
overruled nine times of ten, that never said no, or that took seven seconds each time, looked like any other. The only
change a site could make to a plugin's pack was to switch all of it off.

## The decision

1. **The engine's own verdicts are the measure.** `Evals.CheckHealth` counts each check of the site's packs over 30 days: how
   often it was asked, failed first, was repaired in the same run, gave no answer, what it cost, and how many of its
   findings a person let pass. Two grouped reads, whatever the number of checks.
2. **Five words, one for each check at most**, the first that holds: unsteady, gives no answer, overruled often, slow or
   costly, never fails. Each says why in its own numbers and offers what settles it.

   | Word | When, as shipped |
   |---|---|
   | unsteady | the same version said yes and no of the same work |
   | gives no answer | 5 times or more, and 20 % of its answers |
   | overruled often | 5 findings or more, and people let half of them pass |
   | slow or costly | asked 10 times or more, and 5 seconds on average or 1 dollar in the 30 days |
   | never fails | asked 100 times or more, and it never said no |

   The limits are the app's config, not a setting on the page.
3. **Nothing changes by itself.** A person sets one check for their site: on from Strict only, or only written down. The
   change is kept in `CheckPack.overrides` with why, who and when, and a check never does more than its pack brings it
   with.
4. **A security check takes two people** to get weaker, as a finding of one does (#337): a card in Decisions, which whoever
   asked can't answer. Making it strict again takes one. A pack follows the rule of its checks: switching off one that
   holds a security check, or taking such a check out, takes two as well (`Evals.PackRule`). Taking a pack off a step is the
   workflow's own change; the Audit says which security checks no longer run.
5. **No key, agent or assistant may set a check**: it never lets its own work through.
6. **A check is repaired** when it said no in one round and yes in a later round of the same series: the same run, step and
   check in one try at the step. A loop that comes back is another try, and so is each item of a For each group. The rule
   stands once, in `StepCheck.repaired`, and `Evals.Repairs` reads it.

## What else was weighed

- **Count "repaired" as a pass later in the run.** A loop that comes back with other work would count as a repair.
- **Switch off by itself a check that is unsteady.** A check is a promise to somebody; a person takes it back.
- **A page of charts for each check.** Two counts and a sentence say what to do.

## What follows

- The engine opens a pack with its overrides, so a step has the change from its next run and keeps its profile.
- The numbers of the page are read once for all its sections (`Checks.Numbers`), the month at most once a minute.
