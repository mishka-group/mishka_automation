# Handoff: one look for every state of a decision card (2026-12-18)

Branch `fix/hub-key-window`, PR #212 (open when this was written; check `gh pr view 212 --json state`
before a push). Owner item 8: "In the Decision section, the green highlighting for Approved items
has some UI issues (the check icon is not centred in its square, layout). Review the other colours
used in this section as well and make sure they are consistent and visually clear." The main
checkout's unstaged `mix.lock` is the owner's and stays out of commits.

## What was wrong

1. The settled card (a card just answered, 700 ms) drew its check in the top left of its green
   square, in the list row and in the pane. Cause: `.mk-tick{display:inline-block}` in the page's
   style block is plain CSS and beat the square's Tailwind `flex`, so nothing centred the icon.
2. Each state drew its own look: a rejection and a request for changes also drew a check, the result
   box was green for "asked for changes", an expired card read "Ended" in the list and "Expired" in
   the table and the tab, and the waiting pill and the header square spelled the amber tone by hand
   in hex.

## Done

- `Parts.answer_entry/1` is the one set: Approved and Answered `:ok` + check, Asked for changes
  `:info` + chat, Rejected `:bad` + x, `expired_entry/0` `:mute` + clock ("Expired" everywhere),
  `waiting_entry/0` `:warn` + user, `state_entry/1` picks one for a card. Each entry carries
  `:tone`, `:icon`, `:label` and the tone's classes from `Design.tone/1`; no new colour.
- `Parts.state_square/1`: an icon in a `grid place-items-center` square at `:sm` (24), `:md` (40)
  and `:lg` (48); the animation class `mk-tick` is on the icon only (`lively`), so it never touches
  the square's display. Used by the settled row (`:sm`), the settled pane (`:lg`), the result box
  (`:sm`), the chosen card's header and the phone's expired header (`:md`).
- `Parts.settled_tone/1` is built from `answer_entry/1` (edge and soft tint per tone);
  `result_box/1` takes its tone from the answer, so "asked for changes" is indigo, not green.
- The drawer's icon, tone and chip follow `state_entry/1` (a rejection had a green check circle's
  look before: a rose one with a check).
- The waiting pill, its dot and the header square read `waiting_entry/0`, not hex.

## Left open

- The Reject and Ask for changes windows draw in the indigo primary: #213 (`UIAdapter.window` has
  no tone and serves every page).
- Dark mode needs no work: the admin's dark theme is one filter over the page, so every state keeps
  the same relation to the others.

## Contrast (WCAG AA)

Pill and pane text on its tone's background: ok 4.86, warn 5.37, bad 5.70, info 5.84, mute 6.10,
result box ok 4.95, bad 5.96 (all 4.5 or more). The icon on the stronger tint (`soft`) is a graphic
(3 or more needed): ok 4.35, bad 4.99, info 5.15. Edge bars and dots are not text.

## Checks

Format, `compile --warnings-as-errors` (dev and test), credo `--strict` on the touched files.
Tests in a scratch copy `../mishka_automation_e8` (own `MIX_TEST_PARTITION=e8`, fresh
`mix ash.codegen ci`; the main checkout's ignored migrations hold two `setup` ones), removed after:
`decisions_page_test.exs` and `decisions_parts_test.exs`, 47 pass (4 new in the parts test, 4 new
assertions in the page test).

## Live

The :4030 server does not reload sibling code (FRICTION 2026-12-18) and was not restarted. The
change was checked on a second host server of this lane, `PORT=4038 mix phx.server` in
`mishka_cms` (same dev DB, stopped after), as master (Chrome) and as the site admin (built-in
pane), at desktop and 375 px, in light and dark: a card approved with "Raise anyway" and two
rejected, the answered list, an answered card's result box, an expired card's drawer. No
`[error]` or `[warning]` in the server log and no console error. Screenshots, before and after:
`Elixir/_owner_answers/done-8-shots/`.
