# Kit 2: how a page of the Automation canvas is built

The owner's review (mishka_automation#55) asks for: connected pages, every form and button working, a live feel,
realistic sample data that agrees across pages, and every state drawn. This kit makes that cheap. Read
`pages/Workflow.page`, `pages/Workflows.page` and `pages/Main.page` first: they are the reference.

## Files
- `pages/<Name>.page` one page. Sections: `@@meta` (title, height, tab, eval=1 when it shows the Evals button),
  `@@head` (`label | h1 | sub`, the label may hold links `[Workflows](Workflows)`, all three may hold holes),
  `@@h1` (optional markup beside the title, like a state pill), `@@actions` (buttons right of the title),
  `@@main` (markup), `@@js` (the body of `page(st, H, D)`, returns the values of the template), `@@style` (rare).
- `shell.html` the admin chrome and the shared overlays. `runtime.js` shared behaviour. `data.js` + `data/*.js`
  the one sample world. They are shared by every page, so change them with care; what one family of pages needs goes into its own `data/<family>.js`
  (it is pasted inside `makeData()`, so write `D.x = ...;`).
- `build.py --only A B --tag fam` builds your pages into `../project2/` and a preview `../preview/app-fam.html`.
- `python3 site.py` writes the small local site into `../site/` (shared parts once, one file for each board; `local.js` is its runtime).
- Every total a page shows is counted in `D.sim` (states, levels, the total, and the other two sites when the site switch is on All sites). A page never types a number.
- `node test.mjs static` rules on the built files. `node test.mjs smoke A B --tag fam` presses every control of every
  tab and reports what does nothing or throws. `node test.mjs shot A out.png --tag fam [--store '{"sel":{...}}'] [--state '{"tab":"x"}'] [--t 30] [--click "text|text"]` takes a picture.

## Template rules (the canvas runtime)
- Holes are dotted lookups only: `{{a.b}}`, `{{$index}}`. No expressions. Compute in `@@js`.
- `<sc-for list="{{xs}}" as="x" hint-placeholder-count="3">`, `<sc-if value="{{flag}}" hint-placeholder-val="{{false}}">`. Always the hint.
- Events: `onClick="{{x.pick}}"`, `onChange="{{f.set}}"` (inputs are controlled: `value="{{f.v}}"`).
- A link to another page is `<a href="Other.dc.html" onClick="{{x.go}}">`. Style the `<a>` as the button; never put a `<button>` inside an `<a>`.
- Style macros: `$card $soft $h2 $sub $lbl $cap $pill $chip $btn $btn2 $ibtn $in $mono $num $th $tr $tile $seg $on $off $lnk $more $av $dark $skel $runbar $utab $empty`. Icons: `<ic n="play" s="14"/>` (names in `icons.json`).
- Macros: `<seg x="views"/>` segmented control, `<utabs x="tabs"/>` underline tabs (both from `H.seg`), `<tick v="b.value" e="b.even" o="b.odd"/>` a number that slides when it changes (`H.flip(n)` gives even/odd).
- Classes for hover: `mk-row` (rows), `mk-card` (cards), `mk-btn` (primary), `mk-b2` (secondary), `mk-in` (inputs). Animations: `mk-pulse` (green), `mk-pulse-i` (indigo), `mk-pulse-a` (amber), `mk-blink`, `mk-in`, `mk-fade`, `mk-slide`, `mk-pop`, `mk-glow`, `mk-new`, `$runbar` stripes, `$skel` shimmer.

## H: what a page can call
- State of this page: `H.set({k: v})`, `H.val('k', default)`, `st`.
- Shared between pages (sessionStorage): `H.S` (read), `H.put(patch)` (one level deep merge), `H.sel('wf', default)`.
- Going to another page with a selection: `go: H.go({wf: id})` on the `<a>`. Filters for the target are one-shot hints:
  `H.go({}, {project: 'Content'})`, and the target reads them with `H.pick('stateKey', 'hintKey', default)`.
- `H.seg('key', [['id', 'Label', count]], default)` items for `<seg>`/`<utabs>`; the chosen id is `H.val('key', default)`.
- Forms: declare `H.forms.id = {title, sub, icon, w, submit, note, tabs: [...], fields: [...], done: function (values, init) {}}`
  and open with `onClick="{{x}}"` where `x = H.form('id', initialValues)`. Field kinds: text, num (unit, min, max), area, code,
  select, seg, cards, multi, toggle, secret, level, kv, info, title, picker (a searchable, paged list to tick: `items` or `items(values)` of `{id, name, desc, src, read, rl, rbg, rfg}`, `reads` for the Only reads chip, `per`, `noun`; its view state sits in `fv` under `<key>#` and is never saved). `help` and `text` may be a function of the values typed so far. Per field: `k, label, kind, req, reqText, len, val, opts,
  help, ph, span, tab, when: {k, is|in}, check(v, values)`. Required and range errors show under the field, the tab with an
  error gets a dot, Save shows "Saving…" then calls `done`.
- Drawer for small things: `H.drawer({title, sub, icon, tone, chips: [[text, tone]], sections: [{t, rows|text|code|list|bars|chips|table|note}], actions: [{label, kind, file, sel, do}]})`.
- Confirm: `H.ask({title, text, ok, tone: 'danger', reason: {label, ph, req}, then: function (reason) {}})`.
- Toast: `H.toast(text, {tone: 'ok'|'warn'|'err'|'info', undo: fn, href, linkText, go})`, or `H.say(text)` as a handler.
- Loading: `H.load('key', 420)` then `H.ld('key')` is true for that long: show `$skel` blocks.
- Live: `H.T` seconds since the shared start, `H.sim` (running, runsToday, spend, waiting, cards, loops...). Derive what moves from them.
- Helpers: `H.av(name)`, `H.lv(n)`, `H.pipeX(done, total, color, moving)`, `H.hist('ggar')`, `H.money`, `H.num`, `H.ago`, `H.dur`, `H.left`, colours `H.G H.A H.R H.N H.I`, icon paths `H.P`.

## D: the sample world (keep names and numbers)
`D.people` (14, ids lena oscar sara mina jonas alex tara ben yuki paul rosa karim emma nora), `D.person(id)`, `D.projects`, `D.sites`,
`D.workflows` + `D.wf(id)` / `D.wfAny(id, S)`, `D.live(w, sim)`, `D.row(w, sim, H)`, `D.cards` (c1..c7), `D.STATE`, `D.KIND`, `D.TRIGGER`,
`D.levels`, `D.uses(w)`, `D.wfRuns`, `D.RUNST`, `D.F.newWorkflow(H)`, `D.F.runNow(H, w)`.
Numbers that must agree everywhere: 1,040 workflows (902 healthy, 37 running, 5 waiting, 9 failing, 14 paused, 73 drafts),
levels 212 / 541 / 239 / 48, spend $412.60 of $600, 4 teams and 12 bots (Newsroom 4, Support desk 4, Release crew 3 held, On its own 1),
14 people, 3 sites.

## Pages and how they are reached (file, sidebar `tab`, selection key)
Main overview · Control control (under Overview in the menu) · Workflows workflows · Workflow workflows `wf` · Editor workflows `wf` · Runs runs · Run runs `wf run runState` ·
Templates templates · Decisions decisions `card` · Bots bots · Team bots `team` (newsroom support release solo) · Bot bots `bot` ·
Channel bots `chan` (telegram slack discord) · Connect bots `platform` · People people · Person people `person` ·
Library library · Tool library `tool` · Skill library `skill` · StepType library `stepType` · Hub hub · Server hub `server` ·
Client hub `client` · Mcp hub `mcp` (a key such as shop, readers, or a built in one: all content dev read account) · Knowledge knowledge · Note knowledge `note` · Trust trust · Checks checks · Evals evals · Suite evals `suite` ·
Agents agents · Task agents `task` · Machine agents `machine` · Settings settings · Connection settings `conn` ·
Provider settings `provider` · Plugin settings `plugin`.
A detail page must work for ANY value of its key (other pages link names it has never seen): fall back to a generic record built from the name.

## The MCPs of the hub (`data/mcp.js`, `pages/Hub.page`, `pages/Mcp.page`)
`D.mcp(key, S, T)` is one MCP as a page shows it (tools looked up, keys and sign-ins with their calls, totals counted from its rows), `D.mcpSim(S, T)` the list with its totals, `D.mcpGets(v, person, S)` what a person gets on it, `D.mcpLog`, `D.connect(agent, mode, v)` the ready lines of an agent (`claude codex opencode cursor any`; mode `key`, `browser`, `open`), `D.F.mcp(H, S, init, done)` the New MCP / Edit window. State that the pages keep in the store: `mcpMade`, `mcpEdit`, `mcpState`, `mcpPeople`, `mcpKeys`, `mcpKeyGone`.

## The control room (`pages/Control.page`, `data/control.js`)
`D.CR.graph(sim, S)` gives the boxes and lines of the live map, counted from the same world as every page. `D.CR.trace(k, all)` is one run as a trace
(a run starts every 3 seconds, the pace of "Runs today"), `D.CR.events(T, all, win)` the events of the last `win` seconds, `D.CR.view(k, T, all)` a trace as it stands now,
`D.CR.rates(T, all)` what moved in the last minute, `D.CR.lit(g, seeds)` the boxes a focus lights, `D.CR.match(e, f)` whether an event belongs to a box.
The phone screen of the control room is the screen `control` of `pages/Mobile.page`. A board that is added later goes to the end of `ORDER` in `layout.py`, so the other boards keep their numbers and places.

## State keys the runtime keeps for itself
A page must not use these names for its own state (`H.set`): `form fv fv0 fe ftab fbusy dr cf cfText cfErr pop toasts frozen hq seenAt`. A page that does gets the shared window instead of its own value.

## Names a page must not rely on
The chrome keeps its values under `sh` (`sh.fm`, `sh.dr`, `sh.nav`, `sh.liveText` ...). A page may use any name for its own values. A page can still read `{{siteIsAll}}` and `{{siteName}}` when it does not define them itself.

## Done means
1. No control without a response. Every row or card that names a thing opens it (a page for big things, a drawer for small ones).
2. Every Add, New, Edit opens the complete form with realistic fields, help text, required marks and a working Save.
3. Every tab and filter changes what is shown. A filter that matches nothing shows an empty state with a way out.
4. Destructive actions ask first (with a reason when it matters) and give an Undo when they can.
5. Loading (skeleton on reload or page change), empty, error (with Retry), success (toast or inline) and running states are drawn where they can happen.
6. Something on the page is alive when it should be: counters, a running row, a countdown, a new item sliding in. Subtle only.
7. Words: plain and short, no em or en dash, sentence case. Numbers agree with `D`.
8. `node test.mjs static` and `smoke` report nothing for your pages, and you looked at a picture of every tab.
