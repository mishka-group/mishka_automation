# 10. A refused branch finished, but it is not approved

Found by hand on 2026-12-09 (a group of three approvals, one card ended with no answer); fixed in
PR #123.

## Why

A group of three "Approve as team …" branches with "Enough approvals, 2" succeeded after one card
ended with no answer and one was approved. The ended card's step took its no-answer way out, so its
branch finished, and the gate counted every finished branch as a success. A person who said no, or
a card nobody answered, must never count as a yes.

## The decision

1. **A branch whose person's step ended in a rejection, or whose card ended with no answer, with
   no pipe for that answer, is refused.** It finished (its rows are written, it is not open), but
   what it asked for was not granted. The gate keeps the count as `refused`, a part of `ok`.
2. **Rules that count successes count approved branches** (`JoinRule.approved/1`: `ok - refused`).
   The core's `count` and `approvals` do. `count` still ends as succeeded once every branch ended
   (its output says how many were refused); `approvals` ("Enough approvals") fails the group as
   soon as too many are refused to ever reach the number needed (`lost?/2`).
3. **`all` waits for every branch to finish, a refused one too.** It never says "approved"; a step
   after it reads each branch's own answer.
4. **A plugin rule gets `refused` in its counts** and decides for itself; the default is the core's
   meaning above.
5. **The words follow the count.** The failure sentence says how many were approved, needed and
   refused ("Too few were approved: 1 of 3 approved, 2 needed (2 refused)."), the run page shows
   each approval's own answer and tone, and the Decisions page says an ended card's branch counts as
   refused.

## Consequences

- A card's `on_expire` and `on_reject` still decide where its own step goes; the group decides
  only how the branch counts.
- A refused branch is never a failed branch: a failed branch is an error and follows the group's
  failure rule.
- Tests: `test/mishka_automation/engine/approvals_join_test.exs`,
  `test/mishka_automation/engine/group_cards_test.exs`,
  `test/mishka_automation_web/run_page_group_cards_test.exs`.
