# 102. Checks and learning is tabs with an address each

- Status: accepted
- Date: 2027-01-01
- Links: [#420](https://github.com/mishka-group/mishka_automation/issues/420), ADR 0069 (packs), ADR 0066 (checks of a
  live step)

## Why

The page was one column of six sections that all read at once. A press in a drawer, "See its findings", changed the
filter of a table that stood far below and behind the drawer, so a person saw nothing happen. The address said
neither, so Back left the page.

## The decision

1. **Four tabs in one LiveView**: Checks (packs, rules for a judge), Findings, Lessons, Prompts. The head and the loop
   stand above them. `?tab=` names one, and every filter and open drawer is in the address beside it.
2. **Only the shown tab is drawn**, so the others read nothing. Another page's change is told to the sections that are
   drawn; a section reads as it is opened.
3. **A press that leads elsewhere is a link**, a patch to the tab with its filter and `#checks-tabs`. Each filter that came
   with a link is a chip over the rows, and its × takes that one away.
4. **A check carries its findings.** Its drawer lists the newest, so most questions are answered before any jump.
5. **A part names its tab in `area`**, the field every page part has. `"top"` stands above the tabs, and a part of a plugin
   that names none has a tab of its own. `"checks:sections"` is handed the tabs with the sections.

## What else was weighed

- **One long page with anchors.** It is what was there.
- **A route for each tab.** The head, the loop and the menu's line are shared, and the sections are live components of one
  page already. A patch keeps them and reads only the new tab.
- **A field `tab` of its own on a part.** The core's page part keeps the fields it knows and drops the rest. `area` was
  there, and it was the group a section stood in.

## What follows

- A section has to open from its address alone: what it shows is a function of the query.
- A window of a tab closes when the tab is left.
- A master on All sites sees every site's records on every tab, each with its site, and nothing asks for a site. A
  section is handed `all_sites` and no `site_id` and must read every site's then; the address `site` keeps the tabs to
  one, which a section sees as if that site were picked. A record opens by its address from any pick, and what is
  done to it is done as who the person is on its own site (`Scope.at/2`), so a site admin finds none of another's.
- What is the same on every site, a pack or a check a plugin brings, is one card with the number of sites it is on,
  and opens to one row a site. What a site made is a card of its own.
