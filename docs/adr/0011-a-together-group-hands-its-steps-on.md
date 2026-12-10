# 11. A together group hands its steps on; a for-each keeps them

Amends ADR 0005 (point 8). Found by hand on 2026-12-10 in the workflow "Refund desk": a pipe after
the together group "Score the risk" read `steps.risk.output`, found nothing, and its condition
failed without a word.

## Why

ADR 0005 kept every branch's outputs on its branch row, and the run kept only a reference at the
join. That fits a for-each group, whose branches run the same steps once per item: one step id has
many answers, and the join's list holds them. It does not fit a together group, whose branches run
different steps: a person reads `steps.<a step inside>` after the group as after any group, and
expects it to work.

## The decision

1. **A together group's join puts its branches' steps among the cursor's.** Each branch ran other
   steps, so their ids never clash. The join reads them from the branch rows it already reads for
   the step count (one read in place of the sum, no query added).
2. **A for-each group keeps its steps on its branch rows.** A step after it reads the group through
   `steps.<join>.output`: one entry per item, with what its last step handed on. Reading
   `steps.<a step inside>` from outside a for-each stays unsupported.
3. **The Audit warns about such a read** (`rule: "inner_read"`,
   `MishkaAutomation.Workflow.Definition.warnings/1`), from a step or a pipe's condition, and the
   sentence names `steps.<join>.output`. It is a warning: the workflow still publishes.
4. **Nested groups follow the same rules at every depth.** A together group inside a branch joins
   into that branch's cursor, which its own group's join hands on in turn; a for-each inside any
   group keeps its steps on its rows, and the Audit judges a read by the outermost for-each the
   reader is not in.

## Consequences

- The run's row holds a together group's step outputs, as it holds an in-order group's.
- Tests: `test/mishka_automation/engine/together_reads_test.exs`,
  `test/mishka_automation_web/builder/audit_test.exs` ("a read of a step inside a for-each group").
