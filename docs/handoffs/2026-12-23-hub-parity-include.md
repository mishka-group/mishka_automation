# Handoff: the hub answers what the JSON:API answers, for every extension, #225 (2026-12-23)

ADR 0036 ("Since 2026-12-23") says why, `docs/mcp-hub.md` how a caller uses it.

## Done

- `Hub.QueryFields`: what `filter`, `sort` and `result_type` may name; a sensitive field or a
  master's relationship is `unknown_field`, and the schema does not list it.
- `Hub.AnswerSize`: the cap on an answer (`config :mishka_automation, :hub_answer`), its `note` and
  the page that shrinks when its paths could load too many related records.
- `Hub.Include`: a second level for a resource without JSON:API, related records held to the call's
  site, pages, structs and bytes; `{answered, first_only}` is what it returns.
- `Hub.Limits.secrets/1` reads what a calculation or a version holds too.
- `Hub.Tool.listed_schema/1`: `tools/list` names the related types of `fields` without their field
  lists; `describe_tool` still gives them. Every tool of the group `all`: 414,087 tokens before,
  314,690 after (site admin), 457,035 and 355,043 (master).
- A `master_` calculation or aggregate is offered to a master's twin only.

## How it is held

- `nested_answers_test`: every read of the catalogue, every path and field, two sites
  (`Test.HubRows` makes the rows of any resource). It was run once with mishka_blog and
  mishka_document 0.0.7 plugged in: no gap of `Hub.Parity`, 57 of 61 resources answered related
  records, nothing sensitive and nothing of another site. FRICTION.md says how to do it again.
- `include_test`: the same queries for 1 and for 50 records with two paths.

## Open

- Stage 8 of #225: a real agent on a running site with Blog and Document, as a site user, a site
  admin and a master.
