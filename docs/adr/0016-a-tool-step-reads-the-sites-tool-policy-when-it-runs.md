# 16. A tool step reads the site's tool policy when it runs

Issue #156 (2026-12-11).

## Why

The Library kept, per site, what each tool may do alone (Without asking, Ask first, Never) and
which tools are turned off, but nothing called a tool, so nothing obeyed them. #156 adds the first
caller: a "Use a CMS tool" step (`cms.tool_call`) that runs a tool's Ash action from a workflow.
Two places could hold the rule: the publish (refuse a workflow whose tool is off) or the run.

## The decision

1. **The run reads it, every time.** The step reads `StandIns.tools_off/1` and
   `StandIns.tool_policies/1` (both from the settings cache) when it runs
   (`ToolCall.policy/2`), so a tool turned off after a workflow was published stops at its next
   run. Publishing does not check it.
2. **Off and Never fail the step, never tried again** ("This tool is off.", "This tool never runs
   from a workflow on this site."). The run takes the step's failure path like any final error.
3. **Ask first is a decision card**, the same `%{wait: %{decision: ...}}` an approval step opens
   (`StepType.Human.decision/3`), answered by the run's person unless the step names others
   (`answered_by`). Approved, the step calls the tool; anything else ends it `rejected`. A sandbox
   run with an "ask" stand-in asks only the person who started it, as an approval does.
4. **The call is the person's**: `actor` and `tenant` of the run, and the run's origin
   (`Origin.opts/2`, ADR 0015), so the CMS's policies hold and the event the write fires does not
   start its own workflow again. The step says which resource it may write (`writes_for/1`) unless
   the tool only reads.
5. **Its repeat is unsafe.** An Ash action honours no key of ours, so a tool step is tried once;
   a tool a person must keep (a destroy, locked) keeps the default Never.

## Not done

A tool step does not feed the tool page's call log (the Calls and Used by numbers stay samples,
a `TODO.md` line). Every tool counts as a change (`effect: :undoable`), a read too, since
`reads_when` matches settings and not the tool's action: the sandbox writes a read down and hands
on no records (`sample/2`).
