# 32. A pipe's colour is the person's, its meaning is its kind's; a group's paths are tried in order

2026-12-18. Owner item 17: "When I draw a connection line from the first box to another box, I
say it is success; then from the box to another one I say reject, or another name; and I change
its colour. Not limited, and very easy to use." Plan: `_owner_answers/plan-condition-branches.md`
(local), with the owner's change to it (name and colour at draw time, any colour, no limit on
paths).

Before: a line's tone was its kind's and nothing else. Two lines out of a group with no step that
can fail were both green, and red meant "failure path", which a group with no step does not have.
Two plain lines out of one group were refused with the Definition's sentence, and the order a run
tries the lines in could not be seen or changed.

## The decision

1. **Colour and meaning are apart.** A pipe stores the colour a person picked in its `tone`
   (`MishkaAutomation.Workflow.Draft.Pipe`), and only when it differs from its kind's tone. The
   kind (`MishkaAutomation.PipeKind`) still says what the line means: every rule that asks "is
   this a failure path?" reads the kind, never the colour (`Draft.onwards?/2`, `skipped?/2`, the
   Audit). A red condition line is not a failure path.
2. **The palette is a plugin kind.** `MishkaAutomation.PipeColour` on `automation:pipe_colours`:
   Grey (`plain`), Green (`ok`), Red (`no`), Blue, Purple, Teal, Pink, and Amber (`loop`), which is
   never offered for a line forwards because the canvas routes tone `loop` as a loop. An extension
   adds a colour with one module and one hook.
3. **Any colour of its own.** Beside the palette a pipe may be any `#rrggbb` colour. The builder
   draws its badge's words black or white, whichever reads better. Only a value that is neither
   is refused; a colour close to the loop's amber on a line forwards is an Audit warning, never a
   refusal (`PipeColour.near_loop?/1`, `PipeColour.Amber.too_close?/1`).
4. **Paths out of one group, first match wins.** The lines out of a group on one outcome are its
   paths. Condition lines are tried in the draft's order, the first that holds is taken, and the
   one plain line (kind `always`, shown as "Otherwise") is taken when none holds. The engine
   already ran exactly this (`Draft.pipe_chain/4`); nothing at runtime changed. Running several at
   once is the together group, not a path.
5. **One way to each change.** Colour: the line menu's dots, its "Custom colour…", or the Pipe
   tab's Colour field, all `Document.recolour/4`. Name: the line menu's "Name this path" or the
   Pipe tab's name. Kind: the Pipe kind items or the Pipe tab's switch (`Document.convert/5`).
   Order: Move earlier and Move later (`Document.move_path/3`, the builder's `:move_edge`).
6. **Quick picks name, kind and colour together.** "Success" is the success path where the step
   before has outcomes, else a green condition line; "Reject" the failure path, else the group's
   Otherwise line in red while it has none, else a red condition line; "Otherwise" the grey
   Otherwise line (`Document.name_path/4`). A line made a condition with nothing in When opens
   the Pipe tab with the focus in When.
7. **A second line drawn out of a group is a condition line** in the first colour no line there
   has; one Otherwise line per group and outcome is a draft error with its own sentence. The
   number of condition lines has no limit unless a developer sets `groups.max_paths`.
8. **The badge reads its place at render.** "Otherwise" and the numbers "1.", "2." are drawn by
   `Nodes.pipe_label/1` from the lines that leave the same group, which the builder hands it
   (`siblings`), so they never go stale after a change the builder makes alone (a Remove, undo).

## Not chosen

- *A new pipe kind for red, or a failure with no step.* A group with no step has no outcome, so
  a "failure" there would be a lie on the run page; a condition already compiles to a Choose a
  path step.
- *Storing the tone always.* A draft would then carry the kind's tone for every pipe and a
  template written in code would have to repeat it.
- *Numbers kept in each edge's label.* They went stale when a line was removed; the badge reads
  them from its siblings instead.
- *The word "branch".* A Branch is the engine's row of a together or for-each group (ADR 0005).
