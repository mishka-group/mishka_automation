# 36. A tool answers what JSON:API answers the same person

2026-12-19. #225.

## Why

An agent asked for "the 5 newest blog posts with their latest version" read every post, then each
post again for its versions, and still missed fields: a read answered only its own attributes, at
most 20 records, with no related records and no calculation that takes an argument. The owner
asked that an agent over the MCP get everything the JSON:API gives the same person, so a master's
or an admin's agent can manage the whole CMS and every extension as the admin panel does, limited
only by that person's policies and field policies, never with a sensitive field.

## The decision

1. **The JSON:API is the contract.** `MishkaAutomation.Hub.Parity.gaps/0` compares every JSON:API
   route, field and include path with the catalogue, and a relationship that reads another site
   (multitenancy bypassed with no `site_id` filter). The parity test fails on a new gap; Blog and
   Document list their `master_*` include paths in their own `includes` (mishka_blog#99,
   mishka_document#100).
2. **Sensitive fields stay out at any depth.** `Call.unsecret/2` walks nested records and embedded
   values by the resource each key points to (`Limits.secrets/1`), and the related query of
   `include` selects only public attributes that are not sensitive.
3. **`include` as JSON:API's.** Its paths are the resource's `includes`, or for a resource without
   JSON:API its public relationships to resources with policies. A master is
   offered the `master_*` variants, anyone else the site's; the rest is hidden. Related records are
   loaded after the action with `Ash.load/3` (`reuse_values?: true`), one query a path, as the
   person, capped by `config :mishka_automation, :hub_include` (10 paths, depth 2, 20 related a
   path). An unknown path is refused with the paths it takes.
4. **`fields` by type and `field_inputs`.** `fields` is a list of the tool's own fields or an object
   by type, the included types too; a calculation that takes arguments gets them in `field_inputs`
   by type then calculation. A create and an update take `fields` and `include` and answer only
   them. A removal and a generic action take neither.
5. **The page is the read's.** `limit` goes to the action's `max_page_size`, or
   `config :mishka_automation, :hub_page_size` (100) for a read with no pagination; a developer may
   set less, never more. Open MCPs keep their own smaller page and take no `include`.

## What it costs

A call with `include` runs one more query a path, nothing more without it; a read with `fields`
selects less than one without. The checks are pure and run before anything reads.

## Since 2026-12-23

1. **A second level without JSON:API.** `include` of such a resource goes on from a relationship by
   the same rule, up to `depth`. The schema lists the first level and a pattern for the rest, as
   listing every path would make the tools' list pages longer.
2. **What a query names is held as what it answers.** `Hub.QueryFields` refuses a sensitive field,
   and a relationship only a master reads, in `filter`, `sort` and `result_type`.
3. **A related record is on the call's site.** Every related query is filtered by the site too, so
   a reference that crosses sites answers nothing, also to a master, whose read has no tenant.
4. **An answer has a biggest size** (`Hub.AnswerSize`, `config :mishka_automation, :hub_answer`):
   its first records, `more`, and a `note` that says how to ask for less. A refusal would cost the
   agent the call and tell it nothing.
5. **Held by a test that knows no resource.** `nested_answers_test` seeds a row of each resource on
   two sites, with references that cross them, and asks every read for everything it takes.
6. **The default size is one an agent can read.** Claude Code warns of an answer over 10,000 tokens
   and keeps one over 50,000 letters in a file, so `bytes` is 30,000. An answer over it first loses
   the big objects of a list that named no `fields`, then the end of its long texts, then its last
   records. `text_from` reads a long text on. A call of a script keeps the larger `script` size: the
   script reads it, not the model.
