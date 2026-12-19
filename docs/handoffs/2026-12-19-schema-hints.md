# Handoff: the hub's schema says what the resources declare (2026-12-19)

An agent reading `describe_tool` now gets what a resource already declares, so it sends a call
that passes the first time (ADR 0038). Nothing is written per resource; no query is added.

## Done

- **`Hub.Limits.put/3`** (every input schema, `tools/list` too): an Ash `match` as `pattern`
  (`Limits.pattern/1` leaves out a regex with flags or a PCRE-only token), a literal default as
  `default` (an argument's always, an attribute's on a create), guarded_struct `regex`, `uuid`,
  `utc_datetime` as `pattern`/`format`, and one sentence for `past_datetime`, `future_datetime`,
  `semver`, `max_bytes`, `max_depth`, the sanitizers ("On save: lowercased, repeats dropped."),
  the core's plain-text validator ("HTML tags removed") and a `MishkaSlug.Change` ("Made URL-safe
  on save; read the saved slug from the answer."). Trimming is not said: every Ash string trims.
- **`Hub.Hints.put/3`** (only `describe_tool` and a tool's page in `lua_docs`): `rules`, the
  validation messages and database checks over two columns or the clock, one a field, named by
  it, at most 5, translated; `example`, one call built from the required inputs (an update shows
  `id` and one field).
- **`Hub.Limits.drift/1`** and `schema_hints_test.exs`: a guarded_struct field and its Ash
  attribute that disagree on a length, the choices or `enforce` fail the suite. The same check
  runs in Blog (mishka_blog#99, b89074b: `language` 10) and Document (mishka_document#100,
  438f7f0: note `title` 500, `language` 10, no `archived` on draft review statuses).
- The test resource `Test.HubPost` (`test/support/hub_post.ex`) declares each kind of input.

## Blog post create, as an agent reads it

Before: `title` maxLength 500, `slug` 1 to 255, `status` enum, `required: [title, slug, content]`.
Now also: `title` "On save: HTML tags removed.", `slug` "Made URL-safe on save…", `content`
"On save: only allowed HTML kept.", `status` default `draft`, `language` default `en`,
`published_at` "Must be in the past.", and beside the arguments:

```json
"rules": ["scheduled_publish_at: Scheduled publish time must be in the future.",
          "status: Published posts must have published_at, scheduled posts must have scheduled_publish_at."],
"example": {"input": {"content": "<p>Hello.</p>", "slug": "my-first-post", "title": "A title"}}
```

Cost on that tool: the schema 6188 → 6506 bytes, `Tool.schema/1` about +30 µs, `Hints.put/3`
about 75 µs, no query.

## Open

- guarded_struct saying each op itself, so `Limits` drops its word table: #227 (TODO.md).
- `hub_mcp_sections_form_test.exs:113` ("leave-outs that take out every tool…") fails on master
  95988db5 before this change too; not looked into here.

## Next

- Read `describe_tool` for blog post create on :4030 once the host runs this master.
