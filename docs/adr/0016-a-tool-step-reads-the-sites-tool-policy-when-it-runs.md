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
2. **Off and Never hold it** (since ADR 0055; before that each run failed there): a new start waits, and
   a run already under way waits at the step. A tool a "Never allowed" rule blocks still stops a run under
   way, and what only the call's own input or person decides still fails the step, never tried again.
3. **Ask first is a decision card**, the same `%{wait: %{decision: ...}}` an approval step opens
   (`StepType.Human.decision/3`), answered by the run's person unless the step names others
   (`answered_by`), or the workflow does for a step that names nobody (#405, `Workflow.Answerers`).
   Approved, the step calls the tool; anything else ends it `rejected`. A sandbox run with an "ask"
   stand-in asks only the person who started it, as an approval does.
4. **The call is the person's**: `actor` and `tenant` of the run, and the run's origin
   (`Origin.opts/2`, ADR 0015), so the CMS's policies hold and the event the write fires does not
   start its own workflow again. The step says which resource it may write (`writes_for/1`) unless
   the tool only reads.
5. **Its repeat is unsafe.** An Ash action honours no key of ours, so a tool step is tried once;
   a tool a person must keep (a destroy, locked) keeps the default Never.

## Not done

A tool step does not feed the tool page's call log (the Calls and Used by numbers stay samples,
a `TODO.md` line). In the sandbox every tool counts as a change (`effect: :undoable`), a read too,
since `reads_when` matches settings and not the tool's action: a read is written down and hands on
no records (`sample/2`).

## Added on 2026-12-23: the level reads the tool

The site's policy says whether a tool asks. The workflow's level holds the step besides, by what the
picked tool does (`effect_of/2`, `Trust.Gate.of/2`): a read or an undoable change waits at level 1,
a tool that reaches outside or that nothing takes back waits at levels 1 to 3. An AI step's call of
the same tool is held the same, through the same function (`Trust.Gate.of_tool/1`), and one card and
one yes serve both the level and "Ask first" (#310). A step type of a plugin says what its step does
the same way, with `effect_of/2`, or is held by its own `effect`.
