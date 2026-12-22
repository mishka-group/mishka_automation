# Review rules

What a reviewer of this repo reports, a person or an agent.

**Important** is only this:

- one site, or one person, sees or changes what belongs to another: a read, an action, a hub tool or
  a topic without its tenant or its permission;
- a run, a decision or an outside call happens twice, is lost, or goes on without the person it had to
  ask; money is spent past its budget;
- a secret, a key or personal data lands in a log, an event, a telemetry payload, an error or a page;
- a plugin gate that lets a call through when its plugin fails (`docs/hub-security-review.md`).

Each finding names the file and line, the input that breaks it, and what a person then sees. Without
those it is a question, and is asked as one.

Look twice at: a `bypass`, `authorize?: false`, a migration a resource change needs, a new Ash action
(rule 28), a new reader of who may answer a card (rule 29).

Skip: `mix.lock`, generated files (`documentation/dsls/`, `priv/`), copied skills in `.claude/skills/`,
`develop/`, and what `mix ci` checks (`docs/guardrails.md`).

At most five remarks about style, together at the end; a rule of `AGENTS.md` or of the
`mishka-code-design` skill is named by its number or heading.
