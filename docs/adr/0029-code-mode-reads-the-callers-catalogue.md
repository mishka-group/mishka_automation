# 29. Code mode reads the caller's catalogue: namespaces, fields, errors by code, three docs modes

2026-12-14. #197 stage 5 (#202), closes #196. Stage 3 put about 286 tools in the catalogue
(`Hub.Catalog.for/2`), and code mode (ADR 0021's `lua_eval`) still offered one door,
`hub.call(name, arguments)`, a `lua_docs` that listed every tool at once, an error with only a
`reason`, and a read that answered every field.

Read before deciding: Lua 5.4's manual (tables, `pairs`, metatables, two return values as the
error idiom), ash_lua 0.2.3 (`AshLua.Docs`, `AshLua.Encoder.encode_error/1`, `AshLua.Error`) and
the `lua` library 1.0.2 (`Lua.set!/3` with Elixir functions, `Lua.API` `install/3`, no
coroutines). Amber was read as an example only.

## The decision

1. **`hub.call` stays the one door; `cms.*` is sugar over it.** Each tool the caller may call
   without asking (`Hub.Lua.tools/1`) has a function at `cms.<its name split at : and .>`:
   `blog:blog_post:read` is `cms.blog.blog_post.read`. The function runs the very same code as
   `hub.call` with that name, so every call passes `Hub.Call.run/3`, is counted, judged and
   logged alike.
   - *One root, `cms`.* A tool's first segment as a global (`blog.…`) would shadow Lua's own
     `string`, `table`, `os` the day an extension is called that, and no prefix check is needed.
     ash_lua puts its domains at the top because it owns the whole Lua state; here the script's
     state is shared with the sandbox's own names.
   - *Plain tables, built when the script starts.* `Lua.set!(lua, [:cms], tree)` in
     `Hub.Lua.Api.install/3`, from the tree its starter hands in `given`. Measured with 2,000
     tools: a script starts in 6.4 ms against 1.6 ms with a few, so no lazy `__index`; plain
     tables also make `pairs(cms.blog.blog_post)` list what is there.
   - *Called with a dot and one table.* `cms.x.y.read{}` or `cms.x.y.read({})`, as ash_lua's
     functions take one table. A colon or a second argument raises, since a silent second
     argument would be lost.
   - *A name another holds is left out of the tree,* the first by name kept (two names that split
     to the same path, or a tool where another needs a namespace): it is still reached with
     `hub.call`. The same "no guessing" rule as ADR 0021's full list.
   - *A tool that asks first has no path.* A namespace says what runs; `hub.call` still reaches
     an Ask first tool, which stops the script (the `lua` library has no coroutines, ADR 0021).
2. **`fields` lives at the door, not in Lua.** A read tool takes `fields`, at most 100 names of
   the resource's public attributes (`Tool.field_names/1`): `describe_tool` lists them as an
   enum, the action's query selects only them and the primary key (`AshAi.Tool` `select`), a
   field the policies forbid is left out (Ash answers `%Ash.ForbiddenField{}`, the serializer
   drops it), and a name it does not take refuses the call by name. It is the door's because
   #196 asks it of `call_tool` too; a script passes it in the table like any argument.
3. **An error is ash_lua's table, with a stable `code`.** A call that did not run answers `nil`
   and `Hub.Error.of/1`'s table: `class` (`invalid`, `forbidden`, `not_found`, `unknown`) and
   `errors`, each with `code`, `fields` and `message`. That is the shape of
   `AshLua.Encoder.encode_error/1`, so a script written for ash_lua reads it the same, and Lua's
   own idiom holds: `assert(call(...))` raises it, `local r, err = call(...)` branches on it. The
   codes are the door's reasons (`not_found`, `invalid_input`, `slow_down` with `wait_ms`,
   `person`, `check`, `site`, `failed`). One mapping, pure, so `call_tool` can answer it later.
   - *The action's own codes wait.* Ash AI rescues the action's error and hands only its text
     (`AshAi.Tool.Errors.format/1`), so a missing title is `failed` with the reason in the
     message, not ash_lua's `required`. `Hub.Error.of/1` already passes a door answer
     `{:failed, %{"class" => …, "errors" => …}}` through as it came, the seam for that day (TODO
     line, #201).
4. **`lua_docs` has ash_lua's three modes.** No argument: the index (a short guide, the first
   namespaces with their counts, the topics, the total). `name`: one namespace, one tool by its
   name or its path (with its arguments, `fields` included), or one topic (`filters`,
   `pagination`, `fields`, `errors`, `sites`, the last said differently to a master). `search`:
   the best 20 by `find_tools`'s own ranking (`Catalog.find/4`). `name` and `search` together are
   refused by the strict input (ADR 0025), as ash_lua refuses them. A list holds at most 100
   entries with `more`; a namespace is the paging, so no offset argument.
5. **Cheap: kept per caller, no query.** `Hub.Lua.Docs.surface/1` (the tools, the tree and the
   two maps between names and paths) is kept 60 seconds, Ash AI's own `ttlMs` (ADR 0021), in an
   ETS table its tiny process owns (the core's `SidebarStatus` pattern). The key is the caller's
   site, group, key or person, read only, open door, and its MCP's tools and rules. The index,
   a page, a search and the start of a script read no query while it is kept; expired rows go on
   the next miss. A tool hidden within that time is still named, and the door, judging each call
   as it stands, answers `not_found`: the door is the wall, the surface is a map.

## Not done

- No direct action functions (ash_lua's `blog.blog_post.read` over Ash itself) and no
  `utils.transaction`: every call is a hub call with its rules and log row (#197).
- No offset on `lua_docs` lists: a namespace narrows a long list, and `search` finds across.
- `Catalog.find/4` splits every tool's name and summary again on each search: about 130 ms at
  2,000 tools, 20 ms at today's 286. Catalogue work, left to its lane (FRICTION row).

## Amendment, 2026-12-23: a script a limit stopped hands on what it read

The time limit of a script (ADR 0013) holds for its calls too, so a loop of about ten reads was
stopped with an error and the names of its calls, and an agent read everything again. The limit
stays. The answer of a script a limit stopped (time, instructions, memory) now also holds what its
calls answered up to there, in order (`partial`, with `cut: true`), as much as one answer holds
(`Hub.AnswerSize`). Nothing in it is new to the caller: each came through the door
(`Hub.Call.run/3`) as the caller, with its sensitive fields out. A script that ended by its own
error answers as before.
