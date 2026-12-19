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
   JSON:API its public relationships to resources with policies, one level deep. A master is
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
