# 98. What is live asks by the record, and a key may be trusted with it

- Status: accepted
- Date: 2026-12-26
- Links: [#380](https://github.com/mishka-group/mishka_automation/issues/380), amends ADR 0023 (a rule only takes
  away), ADR 0026 point 4 and ADR 0030 point 3

## Why

"What visitors can see asks first; what they cannot see yet runs alone" is the hub's rule for an
agent's change, and an extension says it with `{:ask, when: [status: ["published"]]}`. That one list
was read twice: as what the call sets, and as what the record is now. The two differ. Marking a
comment as spam is worth a look, the words of a comment that is spam already are not. The tags of a
published post are changed by an action that takes no `status`, so no rule could be written for it.

And a site that has watched one agent keep its prices right for months could not let that agent work
alone: nobody loosens an extension's rule, so each change of a live record made a card. A person who
gets forty cards a day reads none of them.

## The decision

1. **Two lists.** A rule names what a call sets (`when`) and what the record is (`on`), one or both:
   `{:ask, when: [status: ["approved", "spam"]], on: [status: ["approved"]]}`. The core checks both when
   the extension compiles and carries them as `rule_when` and `rule_on`; the hub reads the first
   against the input and the second against the record (`Hub.Rules.called/6`, `Rules.OnRecord`), for an
   agent and for a workflow's step alike. An extension that names no `on` means its `when` for both, as
   before, so no extension has to change on the day the hub does.
2. **An extension may say that a change runs alone** (`:alone`, the map's `alone`): the words of a
   draft, which nothing takes back and nobody but its writer sees. It is the tool's default in place of
   its class's Ask first, so a site still makes it stricter.
3. **One switch, on one key: "May change what is live without asking"** (`HubClient.live_alone`,
   `:trust_live`), on the Rules tab of the key's page. It is off on every new key and sign-in. Turning
   it on takes why, a master or staff of the site who may give the key more than it has (the rule of
   `:change_scope`, `Validations.HubActsAs`), and a key that may change things. Turning it off takes the
   hub's manage area alone. A badge beside the key's name says it is on, and each turn is a line of
   Activity, the first an amber one.
4. **It lifts one ask and nothing else:** the one that comes in because of the record, and only while the
   record stays live. To publish something, to take it off the site or to delete it still asks, and so do a site's own choice and rules, All sites', the MCP's and the
   key's, a tool that always asks (publish, delete, restore), and a tool kept for a person or set to
   Never. The person's permissions decide each call as before.
5. **On the key's own site only.** A master's key may name another site, whose staff trusted nobody.
6. **A key that only reads cannot have it and loses it,** by its own Read only or its MCP's
   (`Hub.OnlyReads`, the one meaning of it, for the pages too), so that letting it write again later does
   not bring the trust back unseen. It goes when the key's scope changes and when its MCP is made to only
   read, or to write again, each time with a line of Activity, as one turned off by hand. An MCP whose
   tools all happen to read is not one that only reads: the badge stays on its keys. A new key made in
   place of a revoked one starts without it.

7. **"Stays live" is read from the rule itself** (`Hub.Rules.StaysLive`, 2026-12-27): the values of its `on`
   are the live ones, or those of its `when` for a rule that names no `on`. The ask stays when the call
   gives such a field another value (a draft, archived, an emptied date), when the action does so by itself
   (a default, `set_attribute`, `atomic_update`) or with a value nobody knows before it runs, and when it
   removes the record. No extension says anything more for it. A live value sent again asks as before when
   the rule's `when` names it: that list is about what a call sets, whatever the record is.

   One shape can't be seen from outside: an action whose own code changes the field, in a change module or
   a function that does not name it. Its extension states such an action with a plain ask,
   `{Article, :retire, :ask}`, and not with `on:`. A plain ask is never lifted by the switch.

## What else was weighed

- **A rule that allows, in the Rules table.** It would break "the strictest wins", the one property that
  lets every source add rules without knowing the others, and "why does this run alone" would have no
  one answer.
- **A site-wide switch.** One press would trust every agent of the site, the one connected tomorrow too.
- **A yes that lasts longer.** A yes is for one call; one for "all like it" is this switch with no page
  that shows it.

## What follows

- The column is `mishka_automation_hub_clients.live_alone`; a host makes its migration.
- The switch works for every rule that names a `when`. The core says the two lists and `alone` of its own
  records from 0.0.11-alpha.3 on; the blog says them with its next release.
- Held by `hub/live_alone_test.exs` (the two lists, what the switch lifts and what it does not, who may
  turn it) and `hub_row_rules_page_test.exs` (the page).
