<!--
SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>

SPDX-License-Identifier: Apache-2.0
-->

# An extension's rule about input holds for the record too

## Where things are

- `hub/rules.ex` `called/6`: the one question for a call, now with the record it names (its id and
  the call's Ash options). `on_record/2` is the tool's own rule when a record could still make the
  verdict stricter; the Audit asks it before a run (`ToolCall.by_input/4` answers `{:record, rule}`).
- `hub/rules/on_record.ex`: the one read, and what each answer of it means.
- `tools/asks_when.ex`: the rule in words, on the Library's list and tool page, the hub's card of
  what an agent may do, an MCP's tools and the decision card's reason.
- Tests: `hub/record_rules_test.exs`, and `hub/input_rules_contract_test.exs` holds every way in.

## Good to know

- An input the call leaves out counts as the action gives it (`Rules.with_input/6`): an argument its
  default, an attribute of a new record its default, one of a changed record only its
  `update_default`. A default only the run knows (a function), and an attribute a `create` sets with
  `set_attribute`, hold. What a change module of its own sets is not seen.
- What visitors see asks first, what they do not see yet runs alone: the core declares it for its
  pages, layouts, components, error pages, hooks, stylesheets and redirects from its next release on.
  `hub/live_page_rule_test.exs` brings the same rules itself until that core is in `mix.lock`.
- `rule_on` beside `rule_when` (ADR 0098): the record's own values. An extension that names none is
  about the record by its `rule_when`. `Rule.about/1` is the one place that says so.
- A key with `live_alone` is not asked for the record on its own site (`Rules.called/6`, `trusted?/2`);
  its switch is `MishkaAutomationWeb.Hub.RowRules`, its line `ToolChange :client_live`.
- Only a rule an extension declares looks at the record. A plugin's rule on
  `"hub:rules"` with `when` is about the input alone, and no page makes one.
- A call that asks for a record reads it once more than before; a tool with no such rule, a create
  and a call whose input already matches read nothing for it.
- The hands-on look at a real Blog post is still a line in `TODO.md`.
