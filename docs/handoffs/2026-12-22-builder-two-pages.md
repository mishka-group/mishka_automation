<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# One workflow open in two pages (#266)

One page edits a workflow and the others watch (the builder's hold, `MishkaCmsBuilder.Hold`). What a
form types is checked against what the form was drawn on, and nothing is saved from a page that watches.

## Where things are

- `builder/typed.ex`: `writable/2` (may this page write, and is the part still what the form shows),
  `refused/3` (says why, draws the form again on what is saved), `edited/3` (typed here, or changed
  elsewhere), `label/3` and `field/1` (the History's words and its 2 second steps).
- `web/builder/parts.ex`: `base/1`, the hidden `_base` of a form (which page drew it, and a mark of the
  part it shows); `if_editing/3`; `close_when_watching/2`.
- `builder/edits.ex` `held/2`: the `before_save` of every form that writes the workflow at once: Rename,
  Tell the owner, Lower the level, Roll back, Save as a template.
- `web/builder/document.ex`: the overlay takes the name, the level and Tell the owner from the
  workflow's own broadcast, with no query; `staged/4` has the Publish button and the pill follow a
  publish, a roll back, an archive, a restore, and a draft that leaves the live version or comes back to
  it (`Publishing.mark/1` tells the two apart), with one read of the stage for each (the message has no
  version numbers) and none for any other change; `quick_picks/3` and `name_path/4` offer a classify step's labels.
- `test/mishka_automation_web/builder/two_pages_test.exs` has it all.

## How a save is refused

1. The page watches (`DocumentSession.locked/2`): the builder's sentence, "You are editing this in another tab" or who is.
2. `_base` was drawn by another page (a dropped connection) and the part changed since: "This part was
   changed in another place". Text typed over a part nobody changed is kept.
3. The draft changed between the check and the write: `apply_ops/4`'s `check:`.

A form a new setting is added to needs nothing. A new typed form needs `Parts.base` beside it, and a new
form that writes at once needs `before_save &Edits.held/2` and `token` in its `defaults`.

What is typed in the last 300 ms before a tab closes is lost (`phx-debounce="300"`): a closing page can't
be relied on to send, so nothing tries to.

A page that only watches says why for Rename too: the rail's button asks the server there
(`Parts.rename/1`), since the browser opens no field on it.

## With the builder

mishka_cms_builder 0.0.6 (PR 90) opens no window on a page that watches, closes one when the draft moves,
and merges the typing in the inputs and the knowledge into one step. A window module that only shows exports
`watching?/0` (the Level drawer does). With 0.0.5 a window opens there, and its save is refused.
