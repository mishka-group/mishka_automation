# Handoff: what of a live workflow is not published

2026-12-26. "Is there something to publish, and what" has one answer on every page.

- **The answer** is `MishkaAutomation.Builder.Publishing`: `changed?/1`, `changes/1` (by name, the Publish window) and
  `changed_fields/1` (each field before and now, "Compare with live"). They never differ from each other: a property over
  every step type, start and way of a group holds it (`test/mishka_automation/builder/nothing_changed_property_test.exs`,
  `NOTHING_CHANGED_RUNS=500` for a long one). A new way to write the same thing belongs in `VersionChanges.read/1`.
- **A draft that does not build** has no defaults to compare. `Builder.Unbuilt.settled/4` builds the live version's
  draft with its parts put in, and writes each part, or value, that makes no other version as the live one has it.
- **The words** are `Builder.WhatChanged`: labels from the step type's `labels/0`, a long text around the first letter
  that differs, a secret named and never shown. A choice is said in the words of its form (`choices/1`, by the end of
  the field's path): a new select of the builder needs a line there.
- **The mark** "Changes not published" is the column `Workflow.unpublished`, kept by `Changes.PutUnpublished` on every
  update that writes what a version is built of. The list reads and filters it with its rows. An action that writes
  the draft past Ash has to say it too. `:mark_unpublished` (`@reboot`) says it of workflows that were live before.
- **The Audit** names what only a publish waits for (`before_publish/5`: the sandbox try, the examples, a type that is
  off) only while something is to be published. A new rule of that kind goes there.
- **Where a run goes after a step** can differ though no step and no pipe does: a step with outcomes of its own goes on
  with each good one since ADR 0092, and a version from before keeps its edges. `VersionChanges` names it
  (`ways_changed`), and says nothing where a changed step or pipe says it already.
- **What a step says of itself** (`Workflow.OwnWords`: its effect, whether it publishes, its risk) goes through the builder,
  its Code view and every copy as it is. No form sets it. A text in the Code view makes a step stricter, never
  looser; a new draft written whole may leave it out, and then `steps_changed` has the step under `looser`. A field
  added to `Workflow.Step` needs a place in `Builder.Document` or in the list of what a build makes, else
  `nothing_changed_property_test.exs` is red.
- **What a start hands** is `Workflow.Handed`: a schedule says every name it hands, so a step that reads another one
  holds the publish (`Changes.Publish`) and the Audit (`not_handed`). A webhook is one warning, and none when a rule of
  its line reads its input. It never runs over a live version.

## Open

- The builder's own "Compare two versions" lists the names only ([#370](https://github.com/mishka-group/mishka_automation/issues/370)).
