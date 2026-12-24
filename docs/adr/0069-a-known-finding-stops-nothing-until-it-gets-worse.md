# 69. A known finding stops nothing until it gets worse

2026-12-24, for #337. A check on a step (ADR 0066) meets old records too: forty posts written before "Every image has alt
text" was a rule would stop every run that touches one, and people would switch the check off.

## The decision

- **A pack is a name, not a copy.** A step names a pack and a profile (`%{"check" => "pack:content", "options" =>
  %{"profile" => "standard"}}`); the engine opens it when the step runs. A check that joins a pack is on in every live
  workflow that uses it, with nothing to publish. The Light, Standard and Strict of the builder are that profile, no longer
  a list written into the step. A pack that is switched off opens to nothing and the step's log says so; one that is gone
  makes the step wait, never pass.
- **Packs and checks come from plugins** (`:check_packs`, and `pack:` on a check). A site adds an installed check with its
  options, or makes a pack of installed ones, on a row of its own (`CheckPack`). Nothing a person types is run: the
  design's "What to run" box is not built, a check that runs a program is a plugin's.
- **What a check found is a row** (`Finding`): new or known. It is the same one by a hash of the work, the check, the
  place and the text with numbers and spaces made equal, so moving a paragraph does not make it new.
- **The work is a record only when the step's type says so** (`records_of/2`), read from the tool's own answer. A model's
  text is always this run's, so a writer cannot make its work look old.
- **Known** is what was there before its check was (the record is older than the check in this workflow), or what a person
  marked, with a reason. It stops nothing. More of it in the same place, or a worse measure, makes it new again.
- **A security check takes two people.** One asks, with a reason, on a card; whoever asked cannot answer it, a master
  included, and no one person answers its run's card either.
- Marking the last new finding of a step as known answers the card of that step, as the person who marked it.

## What it costs

- A step whose checks pass and that has nothing open costs no query more. One with a pack costs one read of the packs; one
  that found something one read and one write of the findings, and once for an old record a read of the versions.
- What was there before is known without anybody looking at it, also for a security check. It is listed under Known, with
  that reason.
- A check cannot be measured on old records for free: the first run that meets each writes its findings.
