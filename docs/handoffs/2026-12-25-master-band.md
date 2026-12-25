<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# The Master view band, the switcher's counts and the one-second rule (#75, #76, #62)

A master on All sites reads over every Automation page which sites they look at and how many workflows each has, and
opens one with a press. The rows of the site switcher carry the same numbers.

## Where things are

- `web/master_band.ex` draws the band, `hooks/topbar_bands.ex` puts it on the core's `topbar:bands`.
- `hooks/topbar_sites.ex` puts the counts on the rows of the core's `topbar:sites`.
- `CountWorkflows.shown/1` reads both from the menu's numbers in memory: no query on any page.
- `MishkaAutomationWeb.Live.follow/2` is how a page follows its topics: `every/0` keeps its reads a second apart. A
  page that reads through `Live.Refresh` (two seconds) keeps the core's `LivePage.follow/3`.
- `Bots.Page.by_wakes/2` orders the bots of People and of a person: the most wakes today first.

## Good to know

- A chip of the band sends the switcher's own `pick`, so a site is picked in one place.
- The core on Hex (0.0.11-alpha.2) takes no `every:` and hands a band no `counts`. With it a burst is still one read
  (the reads are joined), but two bursts in one second are two; and the band's numbers are those of the last page
  change. Both hold with the core's next release and need nothing here: the test of the burst in
  `live_everywhere_test.exs` runs by itself then.
- `config/test.exs` sets `every: 0`, as a test waits for the read and not for the second.
