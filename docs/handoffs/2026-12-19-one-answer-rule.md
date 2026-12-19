# Handoff: one rule for who may answer a card (2026-12-19)

Who a decision card waits for was written four times (the deck's preparation, the answer's
validation, the People roster and the card notices) and the copies disagreed. It is now one rule
in the database, `MishkaAutomation.Decisions.Audience`, built on the local branch
`feat/one-answer-rule` (worktree `../_auto_answer_rule`) from master 775c0d35. Not pushed. No
migration: the rule is calculations and filters, and the `(site_id, state)` index of waits
already serves the open cards.

## Done

- **The rule.** `Audience` builds it as Ash expressions for a person given as values (the Wait's
  `waits_for` and `hub_lock` calculations, with `person_id`, `person_site_id`, `only_named`) or as
  expressions of a row (`row_person/0`, `parent_person/0`) for People. Permission covering is
  `covers/2`, a regex fragment that matches the core's `AccessPermissions.covers?/2` (a property
  test checks it against `covers?/2` on 10,000 pairs). The roles that answer on every site
  at once are one expression on a member row (`ProjectRole.answering_expr/2`).
- **Its readers.** The deck filters on `waits_for` (1 query). Every answer, give and take back
  loads `waits_for` and `hub_lock` (1 query). `Decisions.People.may_answer/2` (Give to, the
  card's people) is one User query. The card notices name the role's people in one query. Hub
  locks for a list are one query (`MayAnswer.locks/2`). People rows count their waiting cards in
  the page's query, and one person's page reads it with no extra query.
- **The numbers at the top of People** (`People.Tiles`) are counted in the database. A page
  computes its first numbers when it opens. After a change, the server asks one viewing page of
  the site to compute them (`Tiles.run/1`, at most once a second) and broadcasts them on
  `Topics.people_tiles/1` to every page. The server itself reads nothing. A plugin adds tiles on
  `Events.people_tiles/0`.
- **The old copies are gone.** `Roster.everyone/2`, `waiting/1`, `waits_for?/3`, `names?/4` and
  `approver?/2` are deleted, as are the validation's `may?/4`, `locked/3` and `acting/1`. The
  frozen reference stays in `test/support/audience_reference.ex`, and the property worlds
  (`audience_property_test.exs`, `AUDIENCE_RUNS=500` for a long run) hold the deck, the answer,
  People rows and the numbers to it, with no drift allowed.
- **Behaviour now follows the answer's validation.** These are the changes for the PR body:
  - The deck reads a card that asks for a role name it does not know as `publisher`; it used to
    drop it.
  - The deck matches permissions as the CMS does: a mid-`*` covers one segment, and a required
    `admin:api:` name never counts.
  - "Assigned to me" drops level cards for a site reader of every card.
  - People's owners and approvers no longer count a holder of only `admin:api:automation:*`.
  - Card notices for a role apply "May answer" and the site's answering roles.

## Numbers (`people/scale_test.exs`, `--include scale`)

1,000 people, 2,000 open and 8,000 answered cards, 20 runs after `ANALYZE`:

| Read | p50 | p95 | Queries |
|---|---|---|---|
| 25 People rows | 49 ms | 53 ms | 3 |
| Numbers with the panel | 416 ms | 423 ms | 5 (counts 81, `on` 207, panel 35, owners 12 ms) |
| One person | 15 ms | 19 ms | 2 |
| Deck of a member | 70 ms | 72 ms | 7 |

## Open

- The PR, when the owner says so: the branch has one commit per step.
- `TODO.md` People:
  - `covers/2` should move to the core;
  - the People rows as a gervaz stream;
  - the Notify step's role audience;
  - the numbers' speed (the `on` count, which needs a person-first rule and an ash_sql fix).
- The Chrome check of People and Decisions on :4030, master and site admin, once the branch runs
  there.

## Gotchas

- Under a tenant an `exists` over the core's `User` hides the masters. Every unrelated User read
  here bypasses multitenancy and filters the site itself (FRICTION 2026-12-19).
- An unrelated aggregate writes its filter three times in the SQL. Keep an `exists`-heavy count
  out of the anchor query (FRICTION 2026-12-19).
- A calculation argument takes a value, never `parent(id)`. A row asks the rule through
  `row_person/0` (FRICTION 2026-12-19).
- `System.monotonic_time/0` can be negative (FRICTION 2026-12-19).
