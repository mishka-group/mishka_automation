  // ===== MCPs of the hub (mishka_automation#188, stage 0): the ones that come with the site and the ones an admin makes =====
  // Every total is counted from the rows below (tools, people, keys, calls), never typed. A made MCP is a row of the site: its address
  // /mcp/<key>, the tools picked by name, who may use it, and the keys and sign-ins on it.
  D.F = D.F || {};
  D.AGENTS = [['claude', 'Claude Code'], ['codex', 'Codex'], ['opencode', 'OpenCode'], ['cursor', 'Cursor'], ['any', 'Any client']];
  D.ACCESS = {
    staff: ['Staff of this site', 'Staff', 'A master, or anyone who holds something under the admin dashboard. The default.'],
    people: ['Only the people I list', 'People', 'Only they, and a master, get a key or may approve an agent on it. Taken off the list, a key stops on its next call.'],
    everyone: ['Everyone of this site', 'Everyone', 'Any signed in person of the site, staff or not. A person who is not staff only reads, and only while "Site users may connect agents" is on.'],
    open: ['Open, no sign-in', 'Open', 'Nobody signs in. Only reads that their own extension opened to anyone. Narrow limits, and off until a master turns it on for the site.']
  };
  D.OPEN_TOOLS = ['blog.read_posts', 'document.read_page', 'cms.search', 'pages.read'];
  D.OPEN_LIMITS = 'Over a limit the answer is 429 with the time to wait. An open MCP has no Ask first, no Lua, no outside server, and no free filter or sort: a tool takes only its own arguments.';
  var MC_BUILT_KEYS = ['all', 'read', 'content', 'dev', 'account'];
  var MC_ACC = ['workflows.list', 'runs.read', 'tasks.list', 'tasks.claim', 'tasks.submit', 'knowledge.search', 'knowledge.save'];
  var MC_BY = { all: 'Mishka Automation', read: 'Mishka Automation', content: 'Mishka CMS', dev: 'Mishka Automation', account: 'Mishka Automation' };
  D.mcpSite = function (id) { var s = D.sites.filter(function (x) { return x[0] === id; })[0] || D.sites[0]; return { id: s[0], domain: s[1] }; };
  D.mcpBuilt = function () {
    var groups = D.HUBGROUPS.concat([{ id: 'account', name: 'Account', path: 'account', tools: MC_ACC.length, tokens: '2,700', mode: 'full list', who: 'A person’s own work and notes', pct: 18, bg: '#8b87ea', servers: [] }]);
    return groups.map(function (g) {
      var list = g.id === 'all' ? D.TOOLS : (g.id === 'read' ? D.TOOLS.filter(function (t) { return t.risk === 'read'; }) : (g.id === 'account' ? MC_ACC.map(function (n) { return D.tool(n); }) : D.TOOLS.filter(function (t) { return g.servers.indexOf(t.server) >= 0; })));
      return { key: g.path, built: true, name: g.name, summary: g.who, site: 'mishka', access: 'staff', readsOnly: g.id === 'read', tools: list.map(function (t) { return t.name; }), g: g, by: MC_BY[g.id], made: 'with the site', state: 'on', mode: g.id === 'all' ? '3 search tools' : g.mode };
    });
  };
  // [key, name, what it is for, site, access, read only, tools, people, share of the tools' calls, made by, made on, state, keys and sign-ins, calls a minute]
  var MC_SEED = [
    { key: 'shop', name: 'Shop desk', summary: 'Orders, invoices and tickets, for the support people', site: 'mishka', access: 'people', readsOnly: false, share: 0.6, by: 'sara', made: '4 Nov',
      tools: ['shop.find_order', 'shop.list_orders', 'shop.read_invoice', 'shop.update_order', 'helpdesk.read_ticket', 'helpdesk.reply', 'knowledge.search', 'shop.export_orders'], people: ['sara', 'tara', 'paul', 'yuki'],
      rows: [{ id: 'shop-desk-sara', name: 'shop-desk-sara', who: 'sara', kind: 'key', w: 5, since: '5 Nov', seen: 'now', online: true, label: 'access key · may change things' }, { id: 'claude-tara-shop', name: 'Claude Code', who: 'tara', kind: 'agent', w: 4, since: '6 Nov', seen: 'now', online: true, label: 'browser sign-in · her laptop' }, { id: 'cursor-paul-shop', name: 'Cursor', who: 'paul', kind: 'agent', w: 1, since: '9 Nov', seen: 'yesterday 16:12', online: false, label: 'browser sign-in · his laptop' }] },
    { key: 'readers', name: 'Docs and posts for readers', summary: 'The public posts and documents of the site, for any agent', site: 'mishka', access: 'open', readsOnly: true, share: 0.5, by: 'lena', made: '19 Nov', rate: 20,
      tools: ['blog.read_posts', 'document.read_page', 'cms.search'], people: [], rows: [] },
    { key: 'helper', name: 'Site helper', summary: 'Search and read, for every signed in person of the site', site: 'mishka', access: 'everyone', readsOnly: true, share: 0.3, by: 'oscar', made: '12 Nov',
      tools: ['cms.search', 'knowledge.search', 'workflows.list', 'pages.read', 'web.fetch'], people: [],
      rows: [{ id: 'claude-lena-helper', name: 'Claude Code', who: 'lena', kind: 'agent', w: 3, since: '13 Nov', seen: 'now', online: true, label: 'browser sign-in · her laptop' }, { id: 'cursor-nora-helper', name: 'Cursor', who: 'nora', kind: 'agent', w: 1, since: '20 Nov', seen: '2 days ago', online: false, label: 'browser sign-in · her laptop' }] },
    { key: 'release', name: 'Release desk', summary: 'GitHub, tests and pull requests for the release crew', site: 'mishka', access: 'staff', readsOnly: false, share: 0.4, by: 'oscar', made: '2 Nov', state: 'paused',
      tools: ['github.read_issue', 'github.list_issues', 'github.read_pull_request', 'github.open_pull_request', 'github.comment', 'repo.search', 'tests.run'], people: [],
      rows: [{ id: 'codex-oscar-release', name: 'Codex', who: 'oscar', kind: 'agent', w: 3, since: '3 Nov', seen: '2 days ago', online: false, label: 'browser sign-in · his laptop' }, { id: 'release-ci', name: 'release-ci', who: 'ben', kind: 'key', w: 1, since: '8 Nov', seen: '3 days ago', online: false, label: 'access key · may change things' }] },
    { key: 'orders', name: 'Orders desk', summary: 'Look up an order and its invoice', site: 'shop', access: 'staff', readsOnly: true, share: 0.35, by: 'yuki', made: '16 Nov',
      tools: ['shop.find_order', 'shop.list_orders', 'shop.read_invoice'], people: [], rows: [{ id: 'claude-yuki-orders', name: 'Claude Code', who: 'yuki', kind: 'agent', w: 1, since: '17 Nov', seen: 'today 11:02', online: false, label: 'browser sign-in · her laptop' }] },
    { key: 'docs_search', name: 'Docs search', summary: 'Find a page of the product docs', site: 'docs', access: 'open', readsOnly: true, share: 0.25, by: 'mina', made: '21 Nov', rate: 30,
      tools: ['document.read_page', 'cms.search'], people: [], rows: [] }
  ];
  // Every MCP of the world as one list: built in, seeded and made in the form, with what the page changed laid over them.
  D.mcpRaw = function (S) {
    var ed = S.mcpEdit || {}; var st = S.mcpState || {}; var ps = S.mcpPeople || {};
    var made = (S.mcpMade || []).map(function (m) { return Object.assign({ rows: [], share: 0.3, by: 'you', made: 'just now', fresh: true }, m); });
    return D.mcpBuilt().concat(MC_SEED).concat(made).map(function (m) {
      var o = Object.assign({}, m, m.built ? {} : (ed[m.key] || {}));
      o.state = m.built ? 'on' : (st[m.key] || m.state || 'on');
      if (ps[m.key]) { o.people = ps[m.key]; }
      return o;
    });
  };
  var mcpLiveCalls = function (key, T) { return Math.floor(T / (8 + key.length % 5)); };
  var mcpSplit = function (total, rows) {
    var sum = rows.reduce(function (a, r) { return a + r.w; }, 0) || 1; var left = total;
    rows.forEach(function (r, i) { r.calls = i === rows.length - 1 ? left : Math.floor(total * r.w / sum); left -= r.calls; });
    return rows;
  };
  // One MCP as a page shows it: its tools looked up, its keys and sign-ins with their calls, the totals counted.
  D.mcp = function (key, S, T) {
    var k = String(key || 'shop'); var raw = D.mcpRaw(S).filter(function (m) { return m.key === k; })[0]; var known = !!raw;
    if (!raw) { var nm = k.replace(/[_-]+/g, ' '); raw = { key: k, name: nm.charAt(0).toUpperCase() + nm.slice(1), summary: 'An MCP of this site', site: 'mishka', access: 'staff', readsOnly: true, share: 0.2, by: 'oscar', made: 'last month', state: 'on', tools: D.TOOLS.filter(function (t) { return t.risk === 'read'; }).slice(0, 4 + k.length % 3).map(function (t) { return t.name; }), people: [], rows: [] }; }
    var recs = []; var gone = [];
    raw.tools.forEach(function (n) { var t = D.TOOLS.filter(function (x) { return x.name === n; })[0]; if (t) { recs.push(t); } else { gone.push(n); } });
    var live = raw.state === 'on'; var kg = S.mcpKeyGone || {}; var open = raw.access === 'open';
    var rows;
    if (raw.built) {
      rows = D.CLIENTS.filter(function (c) { return c.group === raw.name; }).map(function (c) { return { id: c.id, name: c.name, who: c.who, kind: c.kind, w: 1, since: c.since, seen: c.seen, online: c.online, label: c.as, calls: c.calls + (c.online ? D.clientLive(c, T) : 0), clientId: c.id }; });
    } else {
      var made = (raw.rows || []).concat((S.mcpKeys || {})[k] || []).filter(function (r) { return !kg[r.id]; }).map(function (r) { return Object.assign({}, r); });
      var onList = raw.people || [];
      made.forEach(function (r) { r.stopped = raw.access === 'people' && !!r.who && onList.indexOf(r.who) < 0; });
      var base = recs.reduce(function (a, t) { return a + Math.round(t.calls * raw.share); }, 0);
      var total = base + (live ? mcpLiveCalls(k, T) : 0);
      if (open) { rows = [{ id: 'open-' + k, name: 'Anyone, no sign-in', who: '', kind: 'open', w: 1, since: 'since it opened', seen: live ? 'now' : 'paused', online: live, label: 'counted by address, none is kept' }]; }
      else { rows = made; }
      mcpSplit(total, rows.filter(function (r) { return !r.stopped; }));
      rows.forEach(function (r) { if (r.stopped) { r.calls = 0; } });
    }
    var calls = rows.reduce(function (a, r) { return a + (r.calls || 0); }, 0);
    var people = raw.built ? rows.map(function (r) { return r.who; }).filter(function (w, i, a) { return w && a.indexOf(w) === i; }) : (raw.access === 'people' ? raw.people : []);
    var staffN = D.people.filter(function (p) { return p.maker; }).length;
    var nPeople = raw.access === 'people' ? people.length : (raw.access === 'staff' ? (raw.built ? people.length : staffN) : (raw.access === 'everyone' ? D.people.length : 0));
    var site = D.mcpSite(raw.site);
    var whoText = raw.built ? 'Staff' : (raw.access === 'people' ? people.length + (people.length === 1 ? ' person' : ' people') : D.ACCESS[raw.access][1]);
    return Object.assign({}, raw, { known: known, recs: recs, gone: gone, nTools: recs.length, nRead: recs.filter(function (t) { return t.risk === 'read'; }).length, nChange: recs.filter(function (t) { return t.risk !== 'read'; }).length,
      rows: rows, keys: rows.filter(function (r) { return r.kind !== 'open'; }).length, calls: calls, live: live, open: open, people: people, nPeople: nPeople, whoText: whoText, domain: site.domain, url: 'https://' + site.domain + '/mcp' + (raw.key === 'all' && raw.built ? '/all' : '/' + raw.key),
      connected: rows.filter(function (r) { return r.kind !== 'open' && !r.stopped; }).map(function (r) { return r.who; }).filter(function (w, i, a) { return w && a.indexOf(w) === i; }).length, mode: raw.mode || (recs.length > 50 ? 'search' : 'full list') });
  };
  // What the hub counts for the whole list: used by the band of the hub page.
  D.mcpSim = function (S, T) {
    var cur = S.site || 'mishka'; var all = D.mcpRaw(S).filter(function (m) { return m.state !== 'gone' && (m.built || cur === 'all' || m.site === cur); });
    var views = all.map(function (m) { return D.mcp(m.key, S, T); });
    var made = views.filter(function (v) { return !v.built; });
    return { total: views.length, built: views.length - made.length, made: made.length, paused: made.filter(function (v) { return v.state === 'paused'; }).length, calls: views.reduce(function (a, v) { return a + v.calls; }, 0), views: views };
  };
  // The list a person would get on this address: its tools, cut to what that person may use.
  D.mcpGets = function (v, pid, S) {
    var p = pid === 'anyone' ? null : D.person(pid); var staff = !!(p && p.maker);
    var permOk = function (t) {
      var need = t.perm; if (!p) { return false; }
      if (pid === 'alex' || need === 'Signed in') { return true; }
      if (need.indexOf('Open Automation') === 0) { return p.may.indexOf('Open Automation') >= 0; }
      if (need === 'A GitHub sign-in') { return D.SIGNINS.github.some(function (r) { return r[0] === pid; }); }
      if (need === 'A Linear sign-in') { return D.SIGNINS.linear.some(function (r) { return r[0] === pid; }); }
      if (need === 'A project role that may edit' || need === 'A project role that may run') { return p.may.some(function (m) { return /^(Publisher|Editor|Runner) in /.test(m); }); }
      if (need === 'A paired machine') { return !!p.agent; }
      if (need === 'The access key') { return false; }
      var area = need.split(' · ')[0];
      return p.project === area || p.may.some(function (m) { return m.indexOf(area) >= 0; });
    };
    return v.recs.map(function (t) {
      var r = { tool: t, ok: true, ask: false, why: 'Its permission is held' };
      if (v.open) { r.ok = D.OPEN_TOOLS.indexOf(t.name) >= 0; r.why = r.ok ? 'Its extension opened it to anyone' : 'Its extension did not open it to anyone'; return r; }
      if (D.toolOff(t, S)) { r.ok = false; r.why = 'Turned off on this site'; return r; }
      if (D.polOf(t, S) === 2) { r.ok = false; r.why = 'Set to Never on this site'; return r; }
      if (v.readsOnly && t.risk !== 'read') { r.ok = false; r.why = 'This MCP is read only'; return r; }
      if (!staff && t.risk !== 'read') { r.ok = false; r.why = 'A person who is not staff only reads'; return r; }
      if (!permOk(t)) { r.ok = false; r.why = 'Needs "' + t.perm + '", which ' + p.name.split(' ')[0] + ' does not hold'; return r; }
      if (D.polOf(t, S) === 1) { r.ask = true; r.why = 'Asks first: a person answers a card'; }
      return r;
    });
  };
  // The calls of one MCP, one every 4 seconds while it is on, built from its own tools and callers.
  D.mcpLog = function (v, T, n) {
    var tools = v.recs; var rows = v.rows.filter(function (r) { return !r.stopped; }); var out = [];
    if (!tools.length || !rows.length) { return out; }
    var head = v.live ? Math.floor(T / 4) : 220; var i = head;
    while (out.length < n && i > head - 400) {
      var t = tools[((i % tools.length) + tools.length) % tools.length]; var r = rows[(((i * 7 + 3) % rows.length) + rows.length) % rows.length]; var secs = 14 * 3600 + 22 * 60 + 7 + i * 4;
      var res = (((i % 13) + 13) % 13 === 4 && t.risk !== 'read') ? 'ask' : (((i % 17) + 17) % 17 === 5 && !v.open ? 'refused' : 'ok');
      var hh = Math.floor(secs / 3600) % 24; var mm = Math.floor(secs / 60) % 60; var ss = secs % 60;
      out.push({ n: i, t: (hh < 10 ? '0' : '') + hh + ':' + (mm < 10 ? '0' : '') + mm + ':' + (ss < 10 ? '0' : '') + ss, who: r.kind === 'open' ? 'Anyone, no sign-in' : r.name + (r.who ? ' · ' + D.person(r.who).name.split(' ')[0] : ''), client: r.clientId || r.id, tool: t.name, res: res, ms: 18 + (i * 37 + t.name.length * 3) % (D.server(t.server).health === 'slow' ? 1500 : 260), fresh: v.live && i === head });
      i--;
    }
    return out;
  };
  // The ready lines for each agent. The key itself is never printed here: the line names an environment variable.
  D.connect = function (agent, mode, v) {
    var url = v.url; var n = 'mishka-' + v.key; var u = n.replace(/-/g, '_'); var KEY = 'MISHKA_MCP_KEY';
    var json = function (o) { return JSON.stringify(o, null, 2); };
    var hdr = function (ref) { return { Authorization: 'Bearer ' + ref }; };
    var A = {
      claude: { title: 'Claude Code', where: 'A terminal, or .mcp.json in the project', blocks: {
        key: [['Add it with the key', 'claude mcp add --transport http ' + n + ' ' + url + ' \\\n  --header "Authorization: Bearer $' + KEY + '"'], ['Or in .mcp.json', json({ mcpServers: Object.fromEntries([[n, { type: 'http', url: url, headers: hdr('${' + KEY + '}') }]]) })]],
        browser: [['Add it', 'claude mcp add --transport http ' + n + ' ' + url], ['Then sign in', '# inside Claude Code, run /mcp\n# or in the terminal:\nclaude mcp login ' + n]],
        open: [['Add it, with no header', 'claude mcp add --transport http ' + n + ' ' + url]] },
        note: { key: 'The key is read from the environment variable ' + KEY + '. Keys are made on the Keys and sign-ins tab.', browser: 'A browser opens and the person signs in to this site. The agent then acts as that person. If a header is set that the hub refuses, Claude Code does not fall back to this sign-in: take the header out.', open: 'Nobody signs in. Send no Authorization header.' } },
      codex: { title: 'Codex', where: '~/.codex/config.toml', blocks: {
        key: [['In config.toml', '[mcp_servers.' + u + ']\nurl = "' + url + '"\nbearer_token_env_var = "' + KEY + '"']],
        browser: [['Add it', 'codex mcp add ' + u + ' --url ' + url], ['Then sign in', 'codex mcp login ' + u]],
        open: [['In config.toml, with the address alone', '[mcp_servers.' + u + ']\nurl = "' + url + '"']] },
        note: { key: 'Codex reads the key from an environment variable. It has no setting for a key written in the file.', browser: 'A browser opens for the sign-in. Nothing secret is written to the file.', open: 'No key and no sign-in.' } },
      opencode: { title: 'OpenCode', where: 'opencode.json', blocks: {
        key: [['In opencode.json', json({ $schema: 'https://opencode.ai/config.json', mcp: { servers: Object.fromEntries([[n, { type: 'remote', url: url, oauth: false, headers: hdr('{env:' + KEY + '}') }]]) } })]],
        browser: [['In opencode.json', json({ $schema: 'https://opencode.ai/config.json', mcp: { servers: Object.fromEntries([[n, { type: 'remote', url: url }]]) } })], ['Then sign in', 'opencode mcp auth ' + n]],
        open: [['In opencode.json, with sign-in switched off', json({ $schema: 'https://opencode.ai/config.json', mcp: { servers: Object.fromEntries([[n, { type: 'remote', url: url, oauth: false }]]) } })]] },
        note: { key: 'Set oauth to false when a header carries the key, or OpenCode tries a browser sign-in first.', browser: 'Leave out oauth and headers. OpenCode finds the sign-in from the 401 answer.', open: 'No headers.' } },
      cursor: { title: 'Cursor', where: '.cursor/mcp.json in the project, or ~/.cursor/mcp.json for all', blocks: {
        key: [['In mcp.json', json({ mcpServers: Object.fromEntries([[n, { url: url, headers: hdr('${env:' + KEY + '}') }]]) })]],
        browser: [['In mcp.json, with the address alone', json({ mcpServers: Object.fromEntries([[n, { url: url }]]) })]],
        open: [['In mcp.json, with the address alone', json({ mcpServers: Object.fromEntries([[n, { url: url }]]) })]] },
        note: { key: 'Cursor reads the key from the environment variable ' + KEY + '.', browser: 'Cursor registers itself as a client by default. This site keeps "Agents may register themselves" off, so turn that on in the Settings of the hub, or use a key.', open: 'No key and no sign-in.' } },
      any: { title: 'Any MCP client', where: 'Streamable HTTP, POST only', blocks: {
        key: [['Try it with curl', 'curl ' + url + ' \\\n  -H "Authorization: Bearer $' + KEY + '" \\\n  -H "Content-Type: application/json" \\\n  -H "Accept: application/json, text/event-stream" \\\n  -d \'{"jsonrpc":"2.0","id":1,"method":"tools/list"}\''], ['Without a key the answer is', 'HTTP 401\nWWW-Authenticate: Bearer resource_metadata="https://' + v.domain + '/.well-known/oauth-protected-resource/mcp", scope="mcp:' + v.key + '"']],
        browser: [['Without a key the answer is', 'HTTP 401\nWWW-Authenticate: Bearer resource_metadata="https://' + v.domain + '/.well-known/oauth-protected-resource/mcp", scope="mcp:' + v.key + '"']],
        open: [['Try it with curl, no header', 'curl ' + url + ' \\\n  -H "Content-Type: application/json" \\\n  -H "Accept: application/json, text/event-stream" \\\n  -d \'{"jsonrpc":"2.0","id":1,"method":"tools/list"}\'']] },
        note: { key: 'A GET is answered 405: there is no stream and no session.', browser: 'That answer is how an agent finds the sign-in. A client that follows the OAuth rules does the rest.', open: 'A GET is answered 405.' } }
    };
    var a = A[agent] || A.claude; var m = a.blocks[mode] ? mode : 'browser';
    return { title: a.title, where: a.where, blocks: a.blocks[m].map(function (b) { return { label: b[0], code: b[1] }; }), note: a.note[m] };
  };
  // The form of an MCP, for New (the hub page) and Edit (its own page). `done(values)` gets what was typed.
  D.F.mcp = function (H, S, init, done) {
    var edit = !!(init && init.key); var all = S.site === 'all'; var cur = all ? '' : (S.site || 'mishka');
    var items = function (vals) { var open = vals.access === 'open';
      return D.TOOLS.filter(function (t) { return !open || D.OPEN_TOOLS.indexOf(t.name) >= 0; }).map(function (t) { var R = D.RISK[t.risk]; return { id: t.name, name: t.name, desc: t.desc, src: t.from, read: t.risk === 'read', rl: R[0], rbg: R[2], rfg: R[3] }; }); };
    var people = D.people.map(function (p) { return { id: p.id, name: p.name, desc: p.role, src: p.project }; });
    var domain = function (vals) { return D.mcpSite(vals.site || cur || 'mishka').domain; };
    var fields = [];
    if (all && !edit) { fields.push({ k: 'site', label: 'Site', kind: 'select', req: true, val: '', opts: [['', 'Pick a site']].concat(D.sites.map(function (s) { return [s[0], s[1]]; })), reqText: 'A master picks the site of the MCP.', help: 'An MCP belongs to one site. You see this because you are a master on All sites.' }); }
    fields.push({ k: 'name', label: 'Name', kind: 'text', req: true, len: 40, ph: 'Shop desk', help: 'What people and agents read. It can be changed later.' });
    if (edit) { fields.push({ k: 'addr', label: 'Address', kind: 'info', span: 2, text: 'https://' + D.mcpSite(init.site || 'mishka').domain + '/mcp/' + init.key + '. It cannot change: agents have it in their setup. A different address is a new MCP.' }); }
    else { fields.push({ k: 'key', label: 'Address', kind: 'text', req: true, len: 40, ph: 'shop', help: function (v) { return 'Its address: https://' + domain(v) + '/mcp/' + (v.key || 'shop'); },
      check: function (v, vals) { var s = vals.site || cur;
        if (!/^[a-z][a-z0-9_]*$/.test(String(v))) { return 'Small letters, digits and "_", starting with a letter.'; }
        if (MC_BUILT_KEYS.indexOf(v) >= 0) { return '"' + v + '" belongs to a built in MCP. Pick another address.'; }
        if (D.mcpRaw(S).some(function (m) { return !m.built && m.key === v && m.site === s && m.state !== 'gone'; })) { return 'This site already has an MCP at /mcp/' + v + '.'; }
        return ''; } }); }
    fields.push({ k: 'summary', label: 'What it is for', kind: 'area', rows: 2, len: 200, span: 2, ph: 'Orders and tickets, for the support people', help: 'One sentence. It is shown on the list and on its page.' });
    fields.push({ k: 'tools', label: 'Tools', kind: 'picker', span: 2, req: true, reqText: 'Pick at least one tool.', items: items, reads: true, per: 20, noun: 'tool', ph: 'Search by name or by what it does',
      help: function (v) { var n = (v.tools || []).length; return 'Pick them by name. A tool of an extension and a tool of an outside server are picked the same way. ' + (n > 50 ? 'More than 50 tools: an agent gets find, describe and call, and searches by meaning.' : 'Up to 50 tools: an agent sees them all at once. Now ' + n + '.'); },
      check: function (v, vals) { if (vals.access === 'open') { var bad = v.filter(function (n) { return D.OPEN_TOOLS.indexOf(n) < 0; })[0]; if (bad) { return 'An open MCP holds only reads that their extension opened to anyone. Take off ' + bad + '.'; } } return ''; } });
    fields.push({ k: 'readsOnly', label: 'Read only', kind: 'toggle', span: 2, val: true, note: 'Tools that change something are left out for every key, even a key that may change things.', check: function (v, vals) { return vals.access === 'open' && !v ? 'An open MCP only reads.' : ''; } });
    fields.push({ k: 't2', kind: 'title', label: 'Who may use it', help: 'Every call still runs as one person, with that person’s own permissions, read again on every call.' });
    fields.push({ k: 'access', label: '', kind: 'cards', cols: 2, span: 2, val: 'staff', opts: ['staff', 'people', 'everyone', 'open'].map(function (a) { return [a, D.ACCESS[a][0], D.ACCESS[a][2]]; }) });
    fields.push({ k: 'people', label: 'The people', kind: 'picker', span: 2, when: { k: 'access', is: 'people' }, req: true, reqText: 'List at least one person.', items: people, per: 7, noun: 'person', plain: true, ph: 'Search people', emptyTitle: 'No people', noneYet: 'Nobody listed yet. Press a person to list them.', help: 'Only they, and a master, get a key or may approve an agent on this MCP. Taken off the list, a key stops on its next call.' });
    fields.push({ k: 'i1', kind: 'info', span: 2, when: { k: 'access', is: 'everyone' }, text: 'A signed in person who is not staff only reads, and only while "Site users may connect agents" is on for this site. Nobody needs to be listed.' });
    fields.push({ k: 'rate', label: 'Calls a minute, for one address', kind: 'num', unit: 'a minute', val: 20, min: 1, max: 120, req: true, when: { k: 'access', is: 'open' }, help: 'All addresses together may make 120 a minute on this MCP: that limit is the site’s.' });
    fields.push({ k: 'i2', kind: 'info', tone: 'warn', span: 2, when: { k: 'access', is: 'open' }, text: 'Open means no sign-in, so nobody is the caller. Only reads that their own extension opened to anyone can be picked. ' + D.OPEN_LIMITS + ' It answers 404 until a master turns on "MCPs without sign-in" for the site.' });
    var f = { title: edit ? 'Edit "' + (init.name || init.key) + '"' : 'New MCP', sub: edit ? 'The address stays the same. Its keys and sign-ins keep working.' : 'A name, an address, the tools it holds and who may use it.', icon: 'layers', w: 820, submit: edit ? 'Save the MCP' : 'Make the MCP', busy: edit ? 'Saving…' : 'Making…', fields: fields,
      note: edit ? 'A tool that was taken off stops answering for every key on the next call.' : 'It is on as soon as it is made. Keys are made on its page, never here.', done: done };
    return f;
  };
