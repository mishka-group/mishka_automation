# Handoff: Autonomy levels in plain words, the site's rule in a drawer, a workflow's own rule

2027-01-01, issue #413.

- **Done**:
  - The pages say what a level does, when the next one opens and what a good run is.
  - "Change the rule" on Autonomy levels opens the site's rule in a drawer (`MishkaAutomationWeb.Trust.SiteRule`), the same
    form as Settings › Plugins. Any plugin's settings save leaves one activity line (`ToolChange`, kind `:plugin_settings`).
  - A workflow's own rule: `Workflow.trust_rule`, `:set_trust_rule`, `MishkaAutomation.Workflow.TrustRule`, the card and the
    window on its Trust tab (`MishkaAutomationWeb.Workflow.RuleWindow`), and the kind `:rule` of the level history.
  - A change of one part of a draft (a level, the memory limits, the settings) goes through `Changes.Draft.put_newest/3`, which
    reads the workflow again under a lock.
- **Rules to keep**:
  - Whatever reads the rule for one workflow reads `Workflow.Trust.rule_of/1`, never `rule/1`. It refuses a workflow read
    without its `trust_rule`, so a `select` must name it.
  - An easier number has the same gate as "Raise anyway" (`Changes.SetTrustRule`), and no agent may call the action
    (`Hooks.AgentActions`).
  - In the workflow's page an event whose name begins with `trust_` goes to `MishkaAutomationWeb.Trust.Decide`.
- **Hosts**: one new column, so `mix ash.codegen` and `mix ash.migrate`.
- **Files for agents**: `GLOSSARY.md` and `CHANGELOG.md` updated, guides 01, 08 and 10 too. `TODO.md`, `usage-rules/` and an ADR
  not needed: nothing is left open, and no event or public API is new.
- **Guessed**: that a stricter or equal own rule needs no reason, that a copy starts with the site's rule, and that an own rule
  stays when the site's changes later.
- **Next**: the pictures of guides 01, 08 and 10 that show the old cards and the Trust tab.
- **Questions for the owner**: none.
