# Handoff: what of a live workflow is not published

2026-12-26. "Is there something to publish, and what" has one answer on every page.

- **The answer** is `MishkaAutomation.Builder.Publishing`: `changed?/1`, `changes/1` (by name, the Publish window) and
  `changed_fields/1` (each field before and now, "Compare with live"). They never differ from each other: a property over
  every step type, start and way of a group holds it (`test/mishka_automation/builder/nothing_changed_property_test.exs`,
  `NOTHING_CHANGED_RUNS=500` for a long one). A new way to write the same thing belongs in `VersionChanges.read/1`.
- **A draft that does not build** has no defaults to compare. `Builder.Unbuilt.settled/4` builds the live version's
  draft with its parts put in, and writes each part, or value, that makes no other version as the live one has it.
- **The words** are `Builder.WhatChanged`: labels from the step type's `labels/0`, a long text around the first letter
  that differs, a secret named and never shown.
- **The mark** "Changes not published" is the column `Workflow.unpublished`, kept by `Changes.PutUnpublished` on every
  update that writes what a version is built of. The list reads and filters it with its rows. An action that writes
  the draft past Ash has to say it too. `:mark_unpublished` (`@reboot`) says it of workflows that were live before.
- **The Audit** names what only a publish waits for (`before_publish/5`: the sandbox try, the examples, a type that is
  off) only while something is to be published. A new rule of that kind goes there.

## Open

- The builder's own "Compare two versions" lists the names only.
- An "AI: classify" step with `unsure: false` that is not the last of its group cannot be published.
