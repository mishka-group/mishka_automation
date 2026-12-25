<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# 72. The machine names its model, and the runner counts

2026-12-25, for #24. It goes on from ADR 0059.

A runner is to start agents by itself. Then the site has to know which model a machine would ask and whether it
can, the runner has to know what that model costs while the agent works, and both have to agree on what was told
to stop, start again or push. Several builders work on the two sides at once, so the shapes come first.

## The decision

1. **The machine names the model.** Its hello holds for each agent the version of its program, the model its own
   settings name and whether it has that model's key: yes or no, never the key. The site sends no key to a
   machine and guesses no model.
2. **The site names the prices.** The envelope holds the model, any other one the agent may ask, and what 1M
   tokens of each cost. A limit in dollars without a price for each of them makes no envelope.
3. **The runner counts where the calls leave the box**, not the agent. The report holds the sums since the try
   began: tokens for each model, their dollars, and what was refused. They are sums and not steps, so a report
   sent twice or lost changes nothing. The agent's own number stays beside them, as its claim.
4. **An order has an id** and comes again until the runner names that id in its hello. It is carried out once.
   `stop` and `restart` are not signed, since the worst a forged one does is to end work that goes on at the
   next try. A `push` writes outside, so it holds signed work.
5. **A task may have no code**: then the envelope names no repository, no commit and no branch, and never one of
   them alone.
6. **The site is updated first.** It hears an older runner as before: every new field of the hello and the report
   may be missing. A runner reads past what it does not know in an envelope. A site older than its runner refuses
   the hello, because a key nobody named is refused.

## Consequences

- The four files in `test/fixtures/coding/` (`envelope`, `report`, `hello`, `orders`) are read by the tests of
  both sides. Whoever changes a shape changes its file, and the other side's tests say what broke.
- Everything a machine counts is still its claim. The site prices the tokens again for its own rows.
