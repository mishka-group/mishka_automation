# Handoff: Knowledge close-out #246, the security review (2026-12-20)

The plan is #228 (`docs/knowledge.md`, ADR 0037). This part of #246 is on `master`.

## What landed

- `docs/knowledge-security-review.md`: each fence #246 names, its answer and the test that holds
  it; linked from `docs/knowledge.md` ("Permissions") and `docs/INDEX.md`.
- `test/mishka_automation/knowledge/security_review_test.exs`: the fences closed here and one
  that a secret in a note's text reaches no log line and no Knowledge event.
- Fixes: a project note in the Site memory only from its people, a reader of every memory or its
  own run (`67d65936`); a linked record with no reach tag is `nobody`'s (`35d00dc8`); an eval
  result names a personal hit "A personal note" (`ef6b0848`); the hub's knowledge answers carry
  a `note` that passages are data (`2d03e88a`).

## Open

- A run's Search Knowledge output holds its person's personal notes: the owner's choice
  (TODO.md, FRICTION.md 2026-12-20). The run side of the search query is #248's code.
- `pdftotext` is stopped, not killed, and its text is not capped (TODO.md).
- The rest of #246: the Chrome pass, the board comparison, the guide.
