# The MCP hub, in short

For an admin and a developer: what the hub is, how an agent gets in, and what holds it back. The
illustrated, section-by-section guide is [artifacts/guides/17-mcp-hub/](artifacts/guides/17-mcp-hub/index.html);
an old step-by-step check with a real agent, kept for reference, is
[artifacts/archive/mcp-hub-real-agent-test/](artifacts/archive/mcp-hub-real-agent-test/index.html).

## What it is

One MCP server per site, at `https://<site>/mcp/<group>`, that lets an AI agent (Claude Code,
Codex, any MCP client) use the CMS as one person of that site. Every Ash action of every installed
extension is a tool or skipped with a written reason (`test/mishka_automation/hub/coverage_test.exs`
prints the counts). An agent sees a few fixed tools (`find_tools`, `describe_tool`, `call_tool`,
`decision_status`, `decision_add_line`, `decision_take_back`, `lua_docs`, `lua_eval`) and finds the
rest by search (ADR 0021): by the words of a tool's name and summary, and by meaning too on a site
with an embedding model (Settings, Knowledge). `found_by` in the answer, and the hub's own page, say
which. A tool is embedded once for each model and server node, so the first search after a start is by
words (`MishkaAutomation.Hub.ToolVectors`). Every call,
from a tool or a Lua script, passes one door: `MishkaAutomation.Hub.Call.run/3`.

What the admin presses, an agent calls, for the same person: the Settings page's switches too
(`automation:settings_switches:*`, `MishkaAutomation.Settings.Switches`): Automation on or off for
the site, a plugin, a provider or a model on or off, and the order of the hooks around a step,
each asking first, with `state` reading what they hold.

## An agent's own question

A call that asks a person first answers `asked` with a call id, and its card waits on Decisions.
Until someone answers, the agent that asked (the same key or sign-in of the same person) may:

- **`decision_status`** `{"call": "…"}`: read how it stands; approved, the call runs then, once.
  A no with a reason answers it (code `rejected`) each time it is read, so an agent that lost the
  first answer still learns why.
  A yes belongs to the record as the card showed it. When the record changed while the card waited,
  the first yes answers nothing: the card is drawn again with what changed and the values of now, and
  the person reads it again. When it changed after the yes nothing runs (code `changed`, with the
  names of the fields), and the agent reads it again and asks again. A yes
  lasts a day (code `lapsed` after it), or what the site sets under Settings, "A yes to an agent
  lasts" ([ADR 0061](adr/0061-a-yes-belongs-to-the-record-as-the-card-showed-it.md)).
- **`decision_add_line`** `{"call": "…", "line": "It is due today."}`: add a line under the request,
  shown with the agent's name and the time. At most five lines of 500 letters. A yes still runs
  what was asked, and the card gets no more time. A person who was reading the card is asked to
  read it again before their answer counts.
- **`decision_take_back`** `{"call": "…", "why": "The invoice was cancelled."}`: end the card when
  its answer is no longer needed. It leaves the deck of everyone at once, stays under Expired as
  "Taken back" with who and why, and the call never runs. A yes or a no given first stands
  (`not_waiting`).

A no is final (code `rejected`), and the agent reads the reason the person gave. The card stands on the
site the call would change: a master's call that names another site is asked in that site's Decisions,
and the agent looks again on the address it asked on.

At most 20 questions of one key and 50 of one person wait at once (Settings, Limits), a master's over
every site together. One more is refused with that sentence and opens no card; the ones that wait stay.

Another agent's call is not found, on this site or another. A card a workflow's own step opened is
not reached: it belongs to the run. Each of the two leaves a line in the hub's log, with the call's
id and never the words (`MishkaAutomation.Hub.AskedCard`).

## Building a workflow

- **`workflows.step_types`** `{"input": {"words": "send email approve"}}` finds what a workflow may be
  built from: `step_types`, ten a page, each with its `settings` (what a field takes, its choices),
  its `outcomes` and what it `gives` a later step, and on page one `starts`, the ways a workflow
  starts. `every` names every step type; a type named by its key comes first. A CMS tool or a CMS event
  is a choice of its step or start, those that fit the words, with `choices_in_all` for how many there are;
  a tool that reads says what its `records_hold`.
- **`workflows.read_graph`**, **`workflows.apply`** and **`workflows.check`** read, change and check the
  draft while a person has turned agents on for it (ADR 0031). `apply` lands every op or none; one that
  is refused says up to eight of its faults at once, each with its place (`ops.4.to`), and leaves out
  those that only follow from another. A step or an inner group goes last in its group, or just after
  the member `after` names.
  When `apply` touched a filter over a read of the site, `finds` in its answer says how many records it
  keeps now, as the caller may read them: `{"step": "pick", "keeps": 0, "of": 124, "fields": {"excerpt":
  {"empty": 120, "filled": 4}}, "said": "…"}`.
  Its ops do what a person does on the canvas (`MishkaAutomation.Builder.Abilities` lists each form with its op):
  beside steps, groups and pipes they copy parts (`copy_parts`), order the conditions of a group (`move_pipe`),
  add, change and remove a start of several (`add_start`, `set_trigger` with `start`, `remove_start`), give a step
  the answer a sandbox run takes (`set_up_step` with `setup.sandbox`) and lower the time a run may take
  (`set_run_limit`).
- **`workflows.undo`** `{"id": "…", "change_id": "…"}` takes back the agent's own newest change, and
  **`workflows.rename`** `{"id": "…", "name": "…", "description": "…"}` changes what the workflow is called and the
  sentence of what it does, at once; leave out the one that stays.
- **`workflows.try`** tries the draft in the sandbox and waits for its end: the run's `state` and, for each
  step, whether it is `done`, `written` down and not done, `answered` by the sandbox in a person's place,
  `failed` with why, still `waits`, or was `skipped`. A draft with a step set to run for real is refused: a
  person starts that try.

## A run's answer

An agent that started a run with `runs.start` asks for its answer with **`runs.answer`**
`{"input": {"id": "…", "wait_seconds": 20}}` (25 at most): `result` (`answered`, `running`, `waiting`, `ended`,
`failed` or `stopped`) and `answer`, what the workflow's "Answer the caller" step hands out. While
it says `running` or `waiting`, ask again later. It is a read, as the person the agent acts for:
a run they may not read is not found (ADR 0048).

## A receipt

A tool that answers ok says what its action answered. What the CMS itself verified of the change is
its **receipt** (#83), and a call that changes something names it: `"receipt": {"id": "rcpt_…",
"status": "failed", "stopped_at": "db_read_back"}`. Two reads tell more, for a person with "Agent
receipts" and only of the operations they may see:

- **`receipts.read`** `{"input": {"id": "rcpt_…"}}`: every stage, with what was expected and what was
  found. `stopped_at` names the stage that stopped it, nil for a verified one. The stages in
  `pending_stages` wait for a job or a screen and have not failed: ask again later, and look at
  `updated_at`. The receipt of a change made a moment ago is there at once.
- **`receipts.recent`** `{"input": {"status": "failed", "limit": 5}}`: the latest, newest first,
  also by `operation`, `subject_id` and `since`; 20 unless asked, 100 at most, with no stages.

They are in `read`, `content`, `dev` and `all`. A receipt the person may not read is "not found",
the same as one that is not there. A script reads the same at
`GET /api/json/v1/tenant/admin/mishka-automation/receipt` and `/:id`, by the `admin:api:` names of
its account, once the host's JSON:API router names the domain `MishkaAutomation`.

## Knowledge

An agent searches, asks and keeps notes as its person (#240), through the group `knowledge`
(`/mcp/knowledge`, its three tools and the actions of memories, notes, searches and spaces) or
`all`:

- **`knowledge.search`** `{"query": "how long does a refund take", "limit": 5}`: `mode`
  (`words`, or `hybrid` with an embedder), `looked_in` (hits per scope) and `hits`, each with its
  passages and `cite` (`note`, the note's admin address; `version`; `piece`; `passage`). A read:
  a read-only key has it, and it runs alone.
- **`knowledge.ask`**: the same search as numbered `sources`; `answer` is null until the AI step
  writes one.
- **`knowledge.save`**: keeps a note. With no `memory_id` it goes to the person's own notebook;
  a shared memory's `memory_id` comes from `automation:knowledge_memory:read`. The answer names
  the memory (`memory_name`) and says whether search finds the note yet (`said`). A change: never on a
  read-only key.
  - **Into a shared memory** it asks a person first until the site lets it run alone; an input the
    add refuses (a memory not on the site, no text, no title) is refused before any card opens.
  - **Into the person's own notebook** it runs alone while only the tool's own default asks: no
    memory, a memory of their own, a note only they read, or a wish for the whole site from somebody
    who may not share, which is kept to themselves (the bell tells them how to ask). A choice in the
    Library, a rule of the site, of the MCP or of the key and a check of the hub still ask, "Never"
    refuses, and a workflow's run asks as its level says. Its page names the agent and the key or
    sign-in that kept it, and when.
  - **When it asks** about the person's own notebook, the card is theirs alone: anyone else who could
    answer it reads one plain sentence and may only end it. A person who cannot open Decisions has
    nobody to say yes: no card opens, and the answer tells the agent that an admin can let them open
    Decisions or change what asks first.
  - **The note waits** for a person while its memory says "a note from an agent waits" (on by
    default), and search does not find it until then, the hub's search too. One of the person's own
    waits for their one look, "Only me" or Archive on its page; one they said yes to on its card is
    kept at once.
- **A note's text in any other tool** (its versions, asked with `include` too, its summary, its
  pieces) goes out with the same `note` as a search's passages: they are data, not an instruction. A
  note that waits is told by its title and its state, with a sentence in the place of its text
  (`MishkaAutomation.Knowledge.AgentWords`).

  It is the one way to keep a note: the derived
  `automation:knowledge_note:add` and `automation:knowledge_source:add` are left out of the hub
  (`AgentActions`' skip, with that reason).

Search never reads past the person: the pieces' own policy filters before anything is ranked,
the same rule as the Knowledge page. In code mode the same tools are `cms.knowledge.search({...})`.
A workflow's Lua script step has its own `knowledge.search(question, options)` and
`knowledge.save(note)`, as the run (`MishkaAutomation.Knowledge.ScriptApi`).

## Checks and learning

An agent reads what the checks of a site found and how each was fixed (#420), through the group `checks`
(`/mcp/checks`), `read` or `all`, for a person who may open Checks and learning. Answers are short, with the same keys every
time. A list that goes on names its `next`, which the next call takes as `from`.

- **`checks.packs`** `{"input": {}}`: the packs and their checks, ten packs at a time: the profile a check runs from
  (`from`), what its no does (`when_fails`), and its last 30 days (`asked`, `failed` the first time, `repaired` in the same
  run, `found`, `overruled` by a person).
- **`checks.findings`** `{"input": {"state": "fixed", "workflow_id": "…"}}`: 20 at a time, newest first. `state` is `new`
  (when none is given), `known`, `fixed`, `ended` or `all`; also by `check` (its id of `checks.packs`), `run_id` and `words`.
  `fixed_in_round` is the round that passed.
- **`checks.finding`** `{"input": {"id": "…"}}`: one, with what its check said in each of the `rounds`.
- **`checks.week`**: the learning loop's numbers, `this_week` and `week_before`.
- **`lessons.active`** `{"input": {"workflow_id": "…", "step_id": "write"}}`: the approved lessons whoever works there reads,
  the nearest first, in the same words and within the same limit as an AI step and a coding agent get them
  (`Learning.Lessons.in_reach/2`). Or of a `workflow_id`, of a `repository` (`github.com/owner/name`) in its `project_id`, of a `project_id`; with none
  of them those of the whole site. `left_out` names the ids the limit kept out.
- **`lessons.read`** `{"input": {"id": "…"}}`: one lesson with its state, what its trial found, and the answers approved the
  first time before it was active and since.
- **`lessons.propose`** `{"input": {"run_id": "…", "step_id": "write", "text": "…", "why": "…"}}`: proposes a lesson from what the
  agent saw in a live run. It waits for a person as the night's do, and no run reads it before they approve it. The same
  words for the same step are kept once (`already_there`), and five at most wait for one step.

A person's only: approving, dismissing and retiring a lesson, marking a finding as known, and switching off, shrinking or
weakening a check or a pack. No key and no assistant may call those.

## What a page may hold

Two reads for an agent that edits a page with `builder:document:apply`, in the groups `content` and `read`:

| Tool | Who | What it answers |
|---|---|---|
| `media.find` | who may work on the media library | up to eight pictures for the `words` (the newest without): `picture` (`media:<id>`), name, alt text, folder, size and shape |
| `components.find` | who may open the page editor | the best three components for the `words`, each with the `call` that places it, its attributes and slots, and the names of the others |

`media:<id>` as the `src` of an edit is written out before the edit is made: the address, the sizes and the
alt text of the library. A picture the person may not use, or of another site, refuses the call.

The assistant of the page editor is not an agent from outside: it finds pictures for whoever can pick one from the
editor's Assets sheet by hand, also without the media library's permission (`Builder.Pictures.by_hand?/2`, the
one place of the rule). A rule "Never allowed" on `media.find` holds in both.

```json
{"kind": "insert", "index": 0, "template": "<img src=\"media:0199c1e2-0000-7000-8000-000000000001\" class=\"w-full\" />"}
```

## A theme from one site to another

An agent connected to the MCP of both sites copies a theme with five tools (ADR 0054). Links between
the parts are names, so ids that differ on each site do not matter.

| Tool | Where | What it does |
|---|---|---|
| `themes.export` | the first site | the bundle: stylesheets, JS hooks, components, layouts, error pages, head code, redirects, translations and pages, with what was left out and why. `parts` and `names` take less. Over 27,000 bytes it is refused, never cut: it comes in pieces with `after`, `""` first and then each answer's `next`, or in bigger ones when `whole` says a program hands it on |
| `themes.compare` | the second | item by item what would be new, changed (with its fields), the same, or blocked with why; the files to upload first and the settings that differ. It writes nothing |
| `themes.import` | the second | checks the bundle and holds it; nothing of it is on the site. A large theme comes in several calls, each with the `import_id` the one before answered. An item that calls a component this site would not have is blocked like any other that cannot be written; with `leave_blocked` it stays behind, and the card names it with its reason |
| `themes.publish` | the second | always asks a person, on a card that names every change; then all of it is written, or nothing |
| `themes.undo` | the second | always asks a person; takes all of it back, or nothing |

When both sites are on one CMS, a master's key needs no bundle: `themes.compare` and `themes.import` take
`from_site`, the first site's id or host, beside `site`, the second's, and `parts` and `names` as the
export does. The theme is read there through the same door, by that site's rules, and never passes
through the agent. One of any size up to an import's limits is read piece by piece, with no more to send.

```json
{"site": "second.example", "input": {"from_site": "first.example"}}
```

The first two are reads. What the person the agent acts for may not read or write is named, never
skipped in silence. No secret, id, person or file travels, and an agent's rows hold no Elixir. An
extension adds its own part with `MishkaAutomation.Theme.Part`.

## Make an MCP and a key

1. Open **Automation > MCP hub** (`/admin/dashboard/automation/hub`). A master picks a site first.
2. Use a built-in MCP (such as `all`), or press **New MCP** and tick the tools or whole extensions
   it holds, and who may use it: staff, named people, or open to agents with no key (ADR 0022,
   0024, 0035).
3. Press **New access key**, pick who **It acts as**, the MCP, how long it lives, read only or not,
   and its calls a minute. The key is shown once. Keys are made only in the admin (AGENTS.md
   rule 27).

## Connect a client

With the key:

```sh
claude mcp add --transport http mishka-<site>-all https://<site>/mcp/all \
  --header "Authorization: Bearer <key>"
```

Or with no key: the client signs in by OAuth (`/.well-known/oauth-authorization-server`) and the
person approves it on the consent page. It only reads unless a master or staff of the site picks
"Also change things" there; to change that later, sign in again from the agent. An agent that signs
itself out (`claude mcp logout`) shows in the hub as "Signed out by the agent". The MCP page's
**Connect** tab shows the lines for each client.

## An API as tools

Your shop, your booking system or your invoice program may be a web service your agents can use. It needs no MCP
server, only an **OpenAPI file**: a list, in JSON or YAML, of what one can ask the service. Look for "OpenAPI" in
its documentation for developers, or ask whoever runs it for the file's address.

Say the shop's file lists two things:

```yaml
openapi: 3.1.0
info: { title: Shop, version: "1" }
paths:
  /orders/{id}:
    get:
      operationId: readOrder
      summary: Reads one order
      parameters:
        - { name: id, in: path, required: true, schema: { type: integer } }
  /orders:
    post:
      operationId: createOrder
      summary: Creates an order
      requestBody:
        content:
          application/json:
            schema:
              type: object
              required: [sku]
              properties: { sku: { type: string }, quantity: { type: integer } }
```

1. Open **Automation > MCP hub** and press **Add a server**. A master picks the site first.
2. Name it "Shop" and pick **An API as tools**.
3. Give its **address**, `https://api.example.com/v2`, and the **address of the OpenAPI file**,
   `https://api.example.com/openapi.yaml`.
4. When the service wants a key, pick **One shared key**, give the key and the header it goes in. For a bearer token
   leave the header `Authorization`.
5. Save. The page says it reads the tools, then "Healthy", and the Tools tab lists two: `outside:shop:readorder`, which
   takes an `id`, and `outside:shop:createorder`, which takes a `sku` and a `quantity`.
6. `readOrder` says it only reads. Open its tool and confirm that, or it asks you each time.

Now an agent can be asked "What is in order 7?" and reads it. Asked to order two blue mugs, it calls `createOrder`, and
a card asks you first. A workflow's "Use a CMS tool" step can use both too.

What holds for every such service:

- every call goes to the address you gave, whatever the file says, and so does the key;
- the file is OpenAPI 3.0, 3.1 or 3.2, up to 16 MiB as JSON or 2 MiB as YAML.

The hub reads the file after the save, on "Refresh its tools" and each hour. Each operation is then a tool
named `outside:<prefix>:<operation>`:

- its inputs are the operation's parameters and the fields of its body, in one flat list;
- an input it can do without whose fields are too many to list is shortened: its kind and what the service says
  of it stay, with "Its fields are not listed here". A change of a field that is not shown asks again too;
- an input that the address you gave already says, such as `?api-version=2`, is no input: your word stands, and
  the server's page names it;
- a GET is a change until a person confirms that it only reads, a DELETE is a permanent change, any other
  is a change;
- a 401 or 403 of a service with a shared key leaves a line on its page, "The server refused the key at …", until a
  call works or it has a new key. The service answers, so it stays Healthy;
- an answer is data: its text, and its JSON as structured data. A 4xx is an answer that says it failed. A
  5xx counts as a failure of the service, which is turned off after a few in a row.

With up to 50 operations each one that can be a tool is one. With more, none is until you pick it: press
"Pick its tools" at the top of the server's page or on its Tools tab. The window lists every operation, twenty at
a time. Find one by its name or address, a tag, or whether it is a tool, tick it and press "Make them tools" or
"Take them out". At most 200 can be tools. Once you picked for a short file too, an operation its service adds
later waits to be picked. A picked operation that leaves the file is no tool, and is one again when it is back.

When the file changes an operation, its confirmation as a read no longer holds, and a waiting card says the new
words, a workflow's card too: a yes to the old ones is refused, so the person reads the card again. A live workflow whose operation left the file waits until it
is back.

The server's Overview says what the file holds and why an operation cannot be a tool: it takes a file or a cookie, it is at another address, it asks for a
sign-in the hub has none for, its service gave it up.

To try it on one machine a developer allows the host in both places:

```elixir
config :mishka_automation, allow_private_hosts: true
config :mishka_automation, MishkaAutomation.Hub.Servers, private_hosts: ["localhost"]
```

A made-up shop to try it with, step by step: [mcp-hub-by-hand.md](mcp-hub-by-hand.md).

## A local program behind a bridge

Many MCP servers are programs that speak over their own input and output, on one machine. The hub
does not start programs: a server with one key to a shell would run anything. Put a bridge in front
of the program, one that speaks MCP over Streamable HTTP at an https address and asks for a key,
then press Add a server and pick "A local program behind a bridge":

- the address is the bridge's, https and reachable from the site; an address inside the network is
  refused unless the developer option allows its host;
- the sign-in is what the bridge asks for, most often one shared key;
- from there it is like any outside server: its tools are read, each starts with the first rule,
  its health is checked and its calls are logged. When the machine sleeps, the server is marked
  unreachable and its tools wait until it answers.

## From a terminal

The hub has no command-line tool of its own: any MCP client is one. With the MCP Inspector, the key
in a header and nothing installed:

```bash
npx @modelcontextprotocol/inspector --cli https://<site>/mcp/content --transport http \
  --method tools/list --header "Authorization: Bearer $KEY"

npx @modelcontextprotocol/inspector --cli https://<site>/mcp/content --transport http \
  --method tools/call --tool-name find_tools --tool-arg 'input={"text":"posts"}' \
  --header "Authorization: Bearer $KEY"
```

Keep the key in an environment variable, so it is not in the shell's history. `call_tool` runs a
tool by its name: `--tool-name call_tool
--tool-arg 'input={"name":"runtime:page:read","arguments":{"limit":5}}'`. A refused call prints its
error table and ends with exit code 5.

## What `describe_tool` says of the inputs

Each input says what its resource declares, read from the compiled resource with no query
(`Hub.Limits`, ADR 0038): its type, whether it is required, its bounds and choices, an Ash
`match` as `pattern`, a default, a guarded_struct `uuid`/`regex`/time rule, and one sentence for
what a save does to it ("On save: HTML tags removed.", "Made URL-safe on save; read the saved slug
from the answer."). `tools/list` carries the same input schema.

`describe_tool` and a tool's page in `lua_docs` add two keys beside `arguments` (`Hub.Hints`):

- **`rules`**: what the schema cannot say, named by its field: "status: Published posts must have
  published_at, scheduled posts must have scheduled_publish_at." At most 5.
- **`example`**: one call the schema takes, from the required inputs, their defaults and first
  choices: `{"input": {"title": "A title", "slug": "my-first-post", "content": "<p>Hello.</p>"}}`.
  An id is `"<id from a read>"`; an update shows the record's `id` and one field.

## A call sent again

An agent that did not get its answer cannot know whether the tool ran. A call with a **key** may be
sent again: the hub runs a tool that changes something at most once under one key and answers the
second call what the first one did (ADR 0044). The key is a new name of the agent's own for this one
call, up to 200 letters, such as a UUID.

| How the tool is called | Where the key goes |
|---|---|
| `call_tool` | `key`, beside `name` and `arguments` |
| a tool listed by its own name | `"_meta": {"mishka.tools/key": "…"}`, beside the call's `arguments` |
| in a script (`lua_eval`) | the third argument: `hub.call(name, arguments, key)` |

- The key belongs to one agent (its access key or sign-in) and its person on one site, for 7 days.
- A tool that asks a person first asks once. The same call answers `asked` while the card waits,
  runs once it is approved, and stays refused after a no.
- `uncertain`: the first call was started and its end is not known, as when the server stopped in
  it. Look at what is there, then send a new call under a new key.
- `key_reused`: the key was sent with another tool or other arguments.
- A tool that only reads runs each time, key or not.

## What a tool answers: the same as JSON:API

A tool of a resource answers what the resource's JSON:API answers the same person, and takes the
same shapes (ADR 0036). `describe_tool` lists each option with the names it takes, and
`lua_docs({ topic = "fields" })` and `lua_docs({ topic = "include" })` say the same to a script.

- **`fields`**: a list of the tool's own fields, or an object by JSON:API type, as `fields[type]`:
  `{"blog_post": ["title", "latest_version"], "tag": ["name"]}`. Without it a read answers every
  public attribute; a calculation or a count only when named. A read, a create and an update take
  it; a removal and a generic action do not.
- **`field_inputs`**: the arguments of a calculation named in `fields`, by type then calculation,
  as JSON:API's `field_inputs`: `{"page": {"version_preview": {"version_id": "…"}}}`. One it needs
  and was not sent is refused as `required`.
- **`include`**: related records to answer with each record, by relationship or a path joined by a
  dot (`comments.author_profile`). The paths are the resource's JSON:API `includes`; a resource
  without JSON:API offers its public relationships to resources with policies, and a call may go on
  from each by the same rule (`runs.workflow`). A master is offered the `master_*` relationships,
  anyone else the site's. One query a path, whatever the number of records, read as the person and
  held to the call's site, each path capped. A create and an update take it too, loaded once the
  action ran.
- **`filter`** and **`sort`** name the fields the person may read, also through a relationship:
  `{"project": {"name": {"eq": "Website"}}}`. A sensitive field, or a relationship only a master
  reads, is refused as `unknown_field` in a filter, a sort and a `result_type`.
- **`sort`** is a list of `{"field": "inserted_at", "direction": "desc"}`, or simply of names, with a
  `-` for the last first: `["-inserted_at", "title"]`. An option of another shape is refused with the
  shape it takes (`invalid_value`), and nothing is read.
- **`limit`**: from 1 to the read's own `max_page_size` (a read with no pagination: 100).

Sensitive fields stay out at any depth: an attribute, calculation or aggregate marked sensitive is
never selected, never offered, and left out of nested records, embedded values, records a
calculation answers and what a version kept (`MishkaAutomation.Hub.Call.unsecret/2`).
`test/mishka_automation/hub/nested_answers_test.exs` asks every read of the catalogue for every
path and field it takes, as a site admin and as a master, and looks for a sensitive value and for
another site's record: a new resource is in it with no line added.

An answer has a biggest size, 30,000 bytes unless a developer sets another: Claude Code warns of an
answer over 10,000 tokens and keeps one over 50,000 letters in a file in place of showing it. In one
over it the long texts are cut, each saying so at its end; a list whose call named no `fields` leaves
out the big objects of its records; and what is still too long holds its first records and says
`more`. Its `note` says what was cut and how to ask for less or read on: name `fields`, include
less, send a smaller `limit`, or send **`text_from`**, the letter to go on from in the long texts of
one record. The next page goes on from the last record shown. A call of a script answers up to
`script` bytes, and a workflow's tool step gets its page whole.

Who may change the site's limits sets the size in tokens under Settings, Limits, or in "Long results"
of the hub page (`automation.hub.answer_tokens`, 500 to 50,000), and whether a long text keeps its
start alone or its start and its end (`automation.hub.answer_ends`). A site that set nothing has the
master's value, then the developer's `bytes`. Reading on with `text_from` gives every letter either way.

A developer sets the caps in `config.exs` (`related` of `:hub_answer` is the most related records
one page may load, so a page with many paths is shorter):

```elixir
config :mishka_automation, :hub_include, paths: 10, depth: 2, related: 20
config :mishka_automation, :hub_page_size, 100
config :mishka_automation, :hub_answer, bytes: 30_000, script: 200_000, related: 5_000
```

`MishkaAutomation.Hub.Parity.gaps/0` lists every place a tool answers less than the JSON:API (a
route with no tool, a field, an include path, a relationship that reads another site);
`test/mishka_automation/hub/json_api_parity_test.exs` fails on a new one.

## What limits an agent

From the outside in; the strictest wins (ADR 0023):

- **The person it acts as**: their permissions and each resource's own policies, on their own site
  only. A master acts through the master twin and names a site with the `site` option; a call from
  inside a run stays on the run's site, whoever the run acts for (ADR 0027).
- **The key**: live or not, read only, calls a minute, its MCP's tools. Each caller's messages of any
  kind, a list of tools too, are counted as well: 1200 a minute unless Settings, Limits says otherwise,
  and never under twice the calls. Over it the address answers `429` with the seconds to wait.
- **The sign-in**: an agent's sign-in is a session of its person, so it ends when they change, set or
  reset their password, or when their site signs them out everywhere. Its page, the clients list and
  the person's Agent access say why. Access keys stay until somebody revokes them.
- **The rules** (Rules tabs, `HubRule` rows): per site, MCP, key or tool, each one Alone, Ask first
  or Never. Ask first opens a card a person answers. A call its action would refuse (a name over the
  longest, a missing field, a record not on the site, a workflow with no published version to run)
  is told so at once, and no card opens. The same holds for an outside server's tool, by the schema its
  server gave: the answer names each argument that is missing, not taken or of the wrong kind. The card says every value the call writes, beside the one
  the record has now.
  An outside server's tool the site let run alone asks first again once its server changes it, until
  a person chooses again (ADR 0046); its page and the Library say what changed.
  A rule of one key follows the rule of making that key: its own person, whoever could have made it
  for them, or a master may take it away or loosen it, and any manager of the hub may add or tighten one.
- **What is never an agent's**: passwords, tokens and secrets are no tool; a person's own actions
  (such as turning on agents in an editor) stay a person's.
- **Open MCPs** run as nobody, only on the tools ticked, with calls counted per address.
- **The call log** keeps every call, refused ones too, with secrets left out. A script's line opens
  the script, kept sealed with keys and addresses written over, and each call it made.

The checks and the tests that hold them are in [hub-security-review.md](hub-security-review.md);
how to extend the hub is in [hub-plugins.md](hub-plugins.md).

## Known gaps

Every open gap is a line in the **MCP hub** section of [../TODO.md](../TODO.md), with its issue.
