# 38. The hub's schema says what the resources already declare

2026-12-19. #201, #225.

## Why

An agent using the hub should send the right data the first time, like a person reading a good
form. `describe_tool` gave Ash AI's schema plus the bounds of #201 (guarded_struct `enum`,
`min_len`, `max_len`, `not_empty`, Ash `one_of` and `string_length`). It did not say an Ash
`match` regex (35 attributes and 15 arguments, some of them hidden choices), a default, what a
save does to a value (tags taken out of a title, an HTML allowlist, a slug rewritten), rules over
two fields ("a published post needs `published_at`"), time rules, or what a call looks like.

The question was whether to put a `GuardedStruct.AshResource` layer on every resource (218 more
of 285) so each states its inputs a second time.

## The decision

1. **No new layer.** guarded_struct stays where a resource takes free text, maps or structs, as
   the code design guide says. On ids, booleans, enums and numbers a guarded line copies what Ash
   already checks, and two copies drift: a scan of the compiled host found 7 lengths and 4 choices
   where guarded_struct and Ash disagreed (Blog and Document), fixed in mishka_blog#99 and
   mishka_document#100.
2. **Publish what is declared, in one place.** `Hub.Limits.put/3` reads the compiled resource:
   an Ash `match` becomes `pattern` (only when an ECMA-262 reader reads it the same way), a
   literal default becomes `default` (an argument's always, an attribute's on a create),
   guarded_struct `regex`, `uuid` and `utc_datetime` become `pattern` and `format`, and
   `past_datetime`, `semver`, `max_bytes`, `max_depth`, the sanitizers, the core's plain-text
   validator and a `MishkaSlug.Change` become one short sentence in the input's description.
   Nothing is written per resource.
3. **Rules and an example where an agent reads one tool.** `Hub.Hints.put/3` adds to
   `describe_tool` and `lua_docs` (not `tools/list`, which a list budget counts) the `rules` a
   schema cannot say (validation messages and database checks over more than one column or the
   clock, one a field, at most 5, translated) and one generated `example` call.
4. **The two sources cannot drift again.** `Hub.Limits.drift/1` names each field whose guarded
   length, choices or `enforce` disagree with its Ash attribute; `schema_hints_test.exs` runs it
   over every resource the suite loads, and Blog and Document run the same check in their own
   suites.

## What it costs

No query. On a blog post create the schema grows by about 320 bytes and `Limits.put/3` by about
30 µs; `Hints.put/3` takes about 75 µs, only on `describe_tool` and `lua_docs`. A hand-written
example per action stays possible later, only where real runs still go wrong.

## Later

A guarded_struct function that says a field's ops in JSON Schema words (for example
`GuardedStruct.Derive.describe/1`), with an optional `describe/1` on a derive extension, so
`MishkaBlog.ContentScrubber` says its own allowlist and `Limits` drops its word table.
