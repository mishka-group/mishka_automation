# 33. A person's page manages the MCPs they may use

2026-12-18. #188, owner item 5.

## Why

An admin who wants to know what an agent may do as one person had to open every MCP and read its
list, and to give that person a key on an MCP they had to start from the MCP. The owner asked for
the other way round too: from the person, see every MCP they may use and why, put them on one,
make them a key, or make an MCP for them.

## The decision

1. **One rule, three shapes.** Who may use an MCP is asked in one place,
   `MishkaAutomation.Hub.Auth`: `refusal/3` for one person and one MCP, `mcps_for/3` as a filter
   on `MishkaAutomation.HubMcp`, `groups_for/2` for the built-in MCPs. A matrix test
   (`test/mishka_automation/hub/person_mcps_test.exs`) proves the three agree for every kind of
   person and MCP, paused or not, site users let in or not.
2. **The list is a list of people.** A person is put only on an MCP of "Only the people I list";
   any other is refused with a sentence that says how to fix it
   (`Validations.HubMcpPersonOnSite`).
3. **The page reads one table.** "MCPs they may use" is `HubMcp`'s own gervaz table in its
   `:person` view, kept to the person by a hidden filter: `:hub_list` and `:master_hub_list`
   take a `person` argument, and `Preparations.HubMcpForPerson` keeps what that person may use or
   waits on, with `person_on` (how, their list row, why they wait, their keys, agents and calls
   today) loaded for every row in two reads (`Hub.Numbers.person_on/3`). The table follows the
   MCPs, their lists and their keys, so a change on the MCP page shows on the person page at
   once, and back.
4. **The page hands, the form fills.** Add to an MCP is the list form of
   `MishkaAutomation.HubMcpPerson` with the person read only; New key is the New access key form
   with "It acts as" read only and the MCPs the person may use; New MCP for them is the New MCP
   form with "Only the people I list" read only and the person on its list. Each fixed value is
   left out of what the form posts and filled in from the page (gervaz's `readonly` and
   `restricted`), so a forged value is never saved, and the resource's own policies and
   validations still decide.
5. **Its buttons are a plugin point.** `"hub:person_actions"` gets the buttons the reader may
   press and answers the ones to draw: a plugin hides one, or adds a link or a button whose
   function runs on the person page, only for a reader it is shown to.
6. **A person on a list is a person of People.** A site user who is only on an MCP's list shows
   on People (`People.Roster`), so the MCP page's people link to their Agent access.

## What it costs

- The person's tab reads more: their permissions once, then the table's page of MCPs with two
  reads for its numbers. New key reads the person and their MCPs again for its choices.
- Take off asks first and has Undo. Its window is a small form (`Hub.Page.TakeOffForm`), the same
  on the person's page and the MCP's: with a live key of theirs on it, a tick revokes it too.
  Undo brings back their place on the list, never a revoked key.
- A master is never on a list: their page has New key only, for themselves.
