# 52. The Evals page names no part, and a number says what it stands on

2026-12-23. #329, #253. Builds on ADR 0051.

## Why

The design draws one page for the suites of every AI part. Most of those parts have no suite yet, some
sites have no model, and people hold different rights to different parts. A page with a list of
parts in it would be edited for each new one, and a share over what nobody checked would be a lie.

## The decision

1. **A row comes from a subject, not from the page.** Opening the page makes the suites that are
   missing (`Evals.Provide`): one for each installed subject, and one for each workflow that holds a
   step the subject names. A part whose subject is not there yet is a pale row that says so.
2. **A workflow's suite belongs to the workflow**: whoever sees the workflow reads it, whoever edits
   it changes it, and it goes when the workflow goes.
3. **Rights are read in the query, once for the page.** The table, the tiles, the views' counts, the
   drawers and a full run all count the suites the reader may see (`Checks.EvalReach`), so no tile
   gives away a part its reader has no right to.
4. **A share stands beside its counts**, is rounded down so that 100% is every example, and leaves out
   what was not checked. "Not checked" is grey with its reason, never green.
5. **What needs a look comes first**: a suite under its bar or with an example that got worse stands
   above the others, so a site with two hundred suites shows its trouble on the first screen.
6. **A full run is a row that groups runs** (`EvalFullRun`). It keeps the order of its suites and its
   turn, and every number of it is summed from its runs. The night is one too, at an hour the site
   keeps. A person's run and the night's never run side by side on one site.
7. **Evals has a switch and a permission of its own.** Off, the pages, the menu entry and every pill
   are gone; the runs a gate waits for go on.

## What was left out

- A list of the parts in a config file: the subjects already say it.
- Numbers kept on the site or on the full run: they would drift from the runs.
- "Checked by nobody" as a warning colour: a new site would open in amber with nothing wrong.
