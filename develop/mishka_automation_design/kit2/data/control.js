  // ===== The control room: one map of the whole install and one stream of events =====
  // Both are made from the same workflows, teams, tools, models and cards as every other page,
  // so a number on the map or in the log is the number on the page it opens.
  D.CR = {};
  var crMod = function (a, n) { return ((a % n) + n) % n; };
  var cr2 = function (n) { return (n < 10 ? '0' : '') + n; };
  var crNum = function (n) { return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ','); };
  var crMoney = function (n) { return '$' + Number(n).toFixed(n > 0 && n < 0.1 ? 4 : 2); };
  var crLow = function (s) { return s.charAt(0).toLowerCase() + s.slice(1); };
  // The clock of the log is the clock of the hub log: 14:22:07 at the shared start.
  D.CR.clock = function (t) { var s = crMod(14 * 3600 + 22 * 60 + 7 + Math.floor(t), 86400); return cr2(Math.floor(s / 3600)) + ':' + cr2(Math.floor(s / 60) % 60) + ':' + cr2(s % 60); };
  // Which workflow starts a run, in turn. One run starts every 3 seconds: the pace of "Runs today".
  var CRSEQ = ['comment-moderation', 'order-confirmation', 'share-post', 'order-confirmation', 'welcome-email', 'comment-moderation', 'publish-post', 'order-confirmation', 'refund-helper', 'comment-moderation',
    'stock-sync', 'order-confirmation', 'daily-digest', 'comment-moderation', 'fix-an-issue', 'welcome-email', 'changelog-writer', 'order-confirmation', 'nightly-cve', 'comment-moderation'];
  // Who does the AI work of a workflow: its team, and the bot for each kind of step.
  var CRWHO = { 'publish-post': ['newsroom', { ai: 'editor', check: 'fact', tool: 'editor' }], 'share-post': ['newsroom', { ai: 'editor' }], 'refund-helper': ['support', { ai: 'refund', tool: 'refund' }], 'daily-digest': ['solo', { ai: 'digest' }] };
  // What a team reaches for on the hub.
  var CRUSE = { newsroom: ['cms', 'github'], support: ['shop', 'cms'], release: ['github', 'automation'], solo: ['cms'] };
  var CRCHAN = ['telegram', 'slack', 'discord', 'github'];
  var crModel = function (name) {
    var hit = null; D.providers.forEach(function (p) { p.models.forEach(function (m) { if (m[1] === name) { hit = { id: m[0], name: m[1], provider: p.id, pin: m[4], pout: m[5] }; } }); });
    return hit || crModel('Claude Haiku 5.5');
  };
  var crServer = function (tool) {
    var id = (D.TOOLS.filter(function (t) { return t.name === tool; })[0] || {}).server || { github: 'github', repo: 'automation', tests: 'automation', shop: 'shop', helpdesk: 'shop', linear: 'linear' }[tool.split('.')[0]] || 'cms';
    return D.SERVERS.filter(function (s) { return s.id === id; })[0] || D.SERVERS[0];
  };
  // One run as a trace: its steps as spans, what each step called, and the events it wrote. The same k always gives the same run.
  D.CR.trace = function (k, all) {
    var key = (all ? 'a' : 's') + k; D._crT = D._crT || {}; if (D._crT[key]) { return D._crT[key]; }
    var w = D.wf(CRSEQ[crMod(k, CRSEQ.length)]); var site = 'mishka.tools';
    if (all && crMod(k, 7) === 3) { if (!D._crO) { D._crO = D.genOther().filter(function (x) { return x.state === 'ok' || x.state === 'run'; }); } w = D._crO[crMod(k * 13, D._crO.length)]; site = w.site; }
    var n = w.steps.length; var no = 49480 + k; var hx = crMod(k * 2654435761 + 97, 4294967296).toString(16); while (hx.length < 8) { hx = '0' + hx; }
    var who = CRWHO[w.id]; var uses = D.uses(w); var fate = w.id === 'fix-an-issue' ? 4 : (w.id === 'stock-sync' ? 0 : (w.id === 'changelog-writer' && crMod(k, 2) === 0 ? 2 : -1));
    var asks = w.id === 'publish-post' || (w.id === 'refund-helper' && crMod(k, 3) === 0);
    var card = D.cards.filter(function (c) { return c.wf === w.id; })[0];
    var chans = String(w.trig.conn || '').toLowerCase().split(', ').filter(function (c) { return CRCHAN.indexOf(c) >= 0; });
    var tr = { k: k, id: 'tr-' + hx, no: no, wf: w.id, name: w.name, project: w.project, site: site, trig: w.trig.kind, trigText: w.trig.text, chans: chans, team: who ? who[0] : '', t0: k * 3, n: n, spans: [], events: [], cost: 0, tin: 0, tout: 0, failed: false, asked: false, calls: 0 };
    var ev = function (dt, lvl, src, what, msg, o) {
      var at = tr.t0 + Math.floor(dt);
      var e = { id: tr.id + '.' + tr.events.length, seq: tr.events.length, t: at, clock: D.CR.clock(at), lvl: lvl, src: src, what: what, msg: msg, k: k, trace: tr.id, no: no, wf: w.id, wfName: w.name, project: w.project, site: site, trig: w.trig.kind, chans: chans, team: tr.team, bot: '', step: -1 };
      if (o) { Object.keys(o).forEach(function (x) { e[x] = o[x]; }); }
      tr.events.push(e);
    };
    ev(0, 'info', 'run', 'run.start', 'Run #' + crNum(no) + ' of "' + w.name + '" started: ' + crLow(w.trig.text));
    if (w.trig.kind === 'chat') { var cn = crMod(k, 2) ? 'slack' : 'telegram'; ev(0, 'info', 'channel', 'channel', cn === 'slack' ? 'Slack: a link arrived in #general' : 'Telegram: a link arrived in "Mishka news"', { chan: cn }); }
    var t = 0; var ai = 0; var tl = 0; var stop = false;
    w.steps.forEach(function (s, i) {
      if (stop) { return; }
      var lab = 'Step ' + (i + 1) + ' of ' + n;
      if (s.kind === 'human' && !asks) { tr.spans.push({ i: i, name: s.name, kind: s.kind, start: t, dur: 0, skip: true, bot: '', kids: [] }); ev(t, 'debug', 'step', 'step.skip', lab + ' skipped: "' + s.name + '" was not needed this time', { step: i }); return; }
      var dur = s.kind === 'human' ? 9 + crMod(k, 4) * 2 : D.DUR[s.kind]; var bot = who && who[1][s.kind] ? who[1][s.kind] : ''; var bad = i === fate;
      var sp = { i: i, name: s.name, kind: s.kind, start: t, dur: dur, bad: bad, bot: bot, kids: [] }; tr.spans.push(sp);
      ev(t, 'debug', 'step', 'step.start', lab + ' started: ' + s.name, { step: i, bot: bot });
      if (s.kind === 'ai') {
        var pm = crModel(String(uses.models[ai % Math.max(1, uses.models.length)] || 'Claude Haiku 5.5').replace(/\s*\(.*\)$/, '')); ai++;
        var tin = 900 + crMod(k * 37 + i * 211, 2400); var tout = bad ? 0 : 180 + crMod(k * 53 + i * 97, 700); var cost = (tin * pm.pin + tout * pm.pout) / 1e6;
        tr.tin += tin; tr.tout += tout; tr.cost += cost; tr.calls++;
        sp.kids.push({ kind: 'model', name: pm.id, start: t + 0.5, dur: dur - 1, bad: bad, note: bad ? 'empty answer, twice' : crNum(tin) + ' in, ' + crNum(tout) + ' out, ' + crMoney(cost) });
        ev(t + dur - 1, bad ? 'error' : 'info', 'model', 'model', bad ? pm.id + ' answered with an empty text, twice' : pm.id + ' answered: ' + crNum(tin) + ' tokens in, ' + crNum(tout) + ' out, ' + crMoney(cost),
          { step: i, bot: bot, model: pm.id, modelName: pm.name, provider: pm.provider, tin: tin, tout: tout, cost: cost, ms: (dur - 1) * 1000 });
      }
      if (s.kind === 'tool') {
        var tn = uses.tools[tl % Math.max(1, uses.tools.length)] || 'cms.read'; tl++; var sv = crServer(tn); var slow = sv.health === 'slow'; var ms = slow ? 1400 + crMod(k * 31, 300) : 40 + crMod(k * 29 + i * 13, 380);
        tr.calls++;
        sp.kids.push({ kind: 'tool', name: tn, start: t + 0.4, dur: Math.max(0.5, ms / 1000), bad: bad, warn: slow && !bad, note: bad ? 'failed' : ms + ' ms through ' + sv.name });
        ev(t + 1, bad ? 'error' : (slow ? 'warn' : (sv.side === 'in' ? 'debug' : 'info')), 'tool', 'tool', bad ? tn + ' failed: ' + (w.error ? crLow(w.error.text) : 'the server did not answer') : tn + (slow ? ' was slow: ' + (ms / 1000).toFixed(1) + ' s through ' : ' ok in ' + ms + ' ms through ') + sv.name,
          { step: i, bot: bot, tool: tn, server: sv.id, serverName: sv.name, ms: ms, conn: bad ? String(w.trig.conn || '') : '' });
        if (!bad && /channel/i.test(s.name)) { ev(t + 2, 'info', 'channel', 'channel', 'Slack: the teaser was posted to #general', { step: i, chan: 'slack' }); }
      }
      if (s.kind === 'check') {
        var score = 0.8 + crMod(k * 7 + i * 3, 19) / 100;
        sp.kids.push({ kind: 'check', name: s.note || 'the rules of the step', start: t + 0.3, dur: dur - 0.6, bad: bad, note: bad ? 'failed' : 'judge ' + score.toFixed(2) });
        ev(t + dur - 1, bad ? 'error' : 'info', 'check', 'check', bad ? 'Check failed: ' + (w.error ? crLow(w.error.text) : 'the judge said no') : 'Check passed (' + (s.note || 'the rules of the step') + '), judge score ' + score.toFixed(2), { step: i, bot: bot, score: score });
      }
      if (s.kind === 'agent') {
        var turns = 14 + crMod(k, 9); var ac = 0.58 + crMod(k * 11, 30) / 100; tr.cost += ac;
        sp.kids.push({ kind: 'agent', name: 'Claude Code on the server', start: t + 0.3, dur: dur - 0.6, note: turns + ' turns, ' + crMoney(ac) });
        ev(t + dur - 1, 'info', 'agent', 'agent', 'Claude Code on the server finished its session: ' + turns + ' turns, ' + crMoney(ac), { step: i, machine: 'server', cost: ac, ms: (dur - 1) * 1000 });
      }
      if (s.kind === 'human') {
        var pr = D.person((card && card.who[0]) || w.owner); tr.asked = true;
        sp.kids.push({ kind: 'decision', name: pr.name, start: t, dur: dur, wait: true, note: 'answered after ' + dur + ' s' });
        ev(t, 'warn', 'decision', 'decision.ask', 'Decision asked: "' + s.name + '". It waits for ' + pr.name, { step: i, card: card ? card.id : '', person: pr.id, personName: pr.name });
        ev(t + dur, 'info', 'decision', 'decision.answer', 'Decision answered: ' + pr.name + ' approved after ' + dur + ' s', { step: i, card: card ? card.id : '', person: pr.id, personName: pr.name, ms: dur * 1000 });
      }
      t += dur;
      if (bad) { stop = true; tr.failed = true; tr.failStep = s.name; ev(t, 'error', 'run', 'run.fail', 'Run #' + crNum(no) + ' of "' + w.name + '" failed at "' + s.name + '"', { step: i, ms: t * 1000 }); return; }
      ev(t, 'debug', 'step', 'step.done', lab + ' done: ' + s.name + ' took ' + dur + ' s', { step: i, bot: bot, ms: dur * 1000 });
    });
    if (!tr.failed) { ev(t, 'info', 'run', 'run.end', 'Run #' + crNum(no) + ' of "' + w.name + '" finished well in ' + t + ' s' + (tr.cost ? ', ' + crMoney(tr.cost) : ''), { ms: t * 1000, cost: tr.cost }); }
    tr.total = t;
    D._crT[key] = tr; return tr;
  };
  // Things the install says by itself, outside a run.
  D.CR.sys = function () {
    if (D._crS) { return D._crS; }
    var rel = D.team('release'); var base = { k: null, trace: '', no: 0, wf: '', wfName: '', project: '', site: 'mishka.tools', trig: '', chans: [], team: '', bot: '', step: -1, what: 'sys', seq: 0 };
    D._crS = [
      { t: 70, lvl: 'warn', src: 'decision', msg: 'A new decision waits: use this teaser for "Release notes 0.0.5"?', card: 'c6', wf: 'share-post', wfName: 'Share a published post', project: 'Content' },
      { t: -33, lvl: 'warn', src: 'conn', msg: 'Slack answered slowly: the token was refreshed on the second try', conn: 'Slack', chans: ['slack'] },
      { t: -95, lvl: 'error', src: 'conn', msg: 'Warehouse API answered 401 again. The next run of "Stock sync" is skipped', conn: 'Warehouse API', wf: 'stock-sync', wfName: 'Stock sync', project: 'Commerce' },
      { t: -152, lvl: 'warn', src: 'budget', msg: rel.name + ' is held: its budget of ' + crMoney(rel.cap) + ' is reached', team: 'release', project: rel.project },
      { t: -204, lvl: 'warn', src: 'trust', msg: '"Fix an issue" dropped from level 2 to level 1 after three failed checks', wf: 'fix-an-issue', wfName: 'Fix an issue', project: 'Engineering' }
    ].map(function (e, i) { var o = {}; Object.keys(base).forEach(function (x) { o[x] = base[x]; }); Object.keys(e).forEach(function (x) { o[x] = e[x]; }); o.id = 'sys.' + i; o.clock = D.CR.clock(o.t); return o; });
    return D._crS;
  };
  // Every event of the last "win" seconds, newest first.
  D.CR.events = function (T, all, win) {
    win = win || 240; var ck = T + '|' + (all ? 1 : 0) + '|' + win; if (D._crE && D._crE.k === ck) { return D._crE.v; }
    var out = []; var head = Math.floor(T / 3); var first = Math.floor((T - win - 70) / 3);
    for (var k = head; k >= first; k--) { D.CR.trace(k, all).events.forEach(function (e) { if (e.t <= T && e.t > T - win) { out.push(e); } }); }
    D.CR.sys().forEach(function (e) { if (e.t <= T && e.t > T - win) { out.push(e); } });
    out.sort(function (a, b) { return b.t - a.t || (b.k || 0) - (a.k || 0) || b.seq - a.seq; });
    D._crE = { k: ck, v: out }; return out;
  };
  // A trace as it stands at second T: which spans are done, which one runs, how far it is.
  D.CR.view = function (k, T, all) {
    var tr = D.CR.trace(k, all); var now = T - tr.t0; var over = now >= tr.total; var waits = false;
    var st = function (x) { if (x.skip) { return 'skip'; } if (now >= x.start + x.dur) { return x.bad ? 'fail' : (x.warn ? 'warn' : 'done'); } if (now >= x.start) { return x.wait ? 'wait' : 'run'; } return 'todo'; };
    var spans = tr.spans.map(function (s) { var state = s.kind === 'human' && !s.skip && now >= s.start && now < s.start + s.dur ? 'wait' : st(s); if (state === 'wait') { waits = true; }
      return { i: s.i, name: s.name, kind: s.kind, start: s.start, dur: s.dur, state: state, bot: s.bot, prog: s.dur ? Math.max(0, Math.min(1, (now - s.start) / s.dur)) : 0,
        kids: s.kids.map(function (c) { return { kind: c.kind, name: c.name, start: c.start, dur: c.dur, note: c.note, state: st(c), prog: Math.max(0, Math.min(1, (now - c.start) / c.dur)) }; }) }; });
    return { tr: tr, now: now, elapsed: Math.max(0, Math.min(now, tr.total)), state: over ? (tr.failed ? 'fail' : 'ok') : (waits ? 'wait' : 'run'), spans: spans };
  };
  // What moved in the last minute, and 12 buckets of 10 seconds for the small charts.
  D.CR.rates = function (T, all) {
    var E = D.CR.events(T, all, 240); var z = function () { return [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]; };
    var r = { runs: 0, models: 0, tokens: 0, tools: 0, toolBad: 0, cost: 0, errors: 0, warns: 0, asks: 0, sRuns: z(), sModels: z(), sTools: z(), sBad: z(), sCost: z(), sAsks: z() };
    E.forEach(function (e) {
      var age = T - e.t; if (age >= 120) { return; } var b = 11 - Math.floor(age / 10); var m = age < 60;
      if (e.what === 'run.start') { r.sRuns[b]++; if (m) { r.runs++; } }
      if (e.what === 'model') { r.sModels[b]++; r.sCost[b] += e.cost || 0; if (m) { r.models++; r.tokens += (e.tin || 0) + (e.tout || 0); r.cost += e.cost || 0; } }
      if (e.what === 'agent') { r.sCost[b] += e.cost || 0; if (m) { r.cost += e.cost || 0; } }
      if (e.what === 'tool') { r.sTools[b]++; if (m) { r.tools++; if (e.lvl === 'warn' || e.lvl === 'error') { r.toolBad++; } } }
      if (e.what === 'decision.ask') { r.sAsks[b]++; if (m) { r.asks++; } }
      if (e.lvl === 'error' || e.lvl === 'warn') { r.sBad[b]++; if (m) { if (e.lvl === 'error') { r.errors++; } else { r.warns++; } } }
    });
    return r;
  };
  // The map. Five columns, read from left to right: what starts work, the work, who does it, what it uses, what guards it.
  // A node says which page it opens (file, sel, hint) and which events are its own (ev).
  D.CR.graph = function (sim, S) {
    var all = S.site === 'all'; var gone = S.archived || {}; var nodes = []; var links = []; var by = {};
    var N = function (o) { o.rows = o.rows || []; o.tags = o.tags || {}; nodes.push(o); by[o.id] = o; return o; };
    var L = function (a, b, tone) { if (by[a] && by[b]) { links.push({ a: a, b: b, tone: tone || 'idle' }); } };
    var zero = function () { return { total: 0, run: 0, wait: 0, fail: 0, pause: 0, draft: 0, ok: 0 }; };
    var byP = {}; var byT = {}; var live = {};
    D.workflows.concat(D.genAll()).concat(D.made ? D.made(S) : []).concat(all ? D.genOther() : []).forEach(function (w) {
      if (gone[w.id]) { return; } var st = D.live(w, sim).state; live[w.id] = st;
      var p = byP[w.project] || (byP[w.project] = zero()); p.total++; p[st]++;
      var k = byT[w.trig.kind] || (byT[w.trig.kind] = zero()); k.total++; k[st]++;
    });
    // 1. Starts from: the six kinds of trigger and the chat platforms that are connected.
    var TR = [['schedule', 'Schedule', 'clock'], ['event', 'CMS event', 'bolt'], ['webhook', 'Webhook', 'link'], ['chat', 'Chat', 'chat'], ['signal', 'Signal', 'pulse'], ['manual', 'By hand', 'play']];
    TR.forEach(function (t) { var c = byT[t[0]] || zero();
      N({ id: 'trig:' + t[0], col: 0, grp: 'Triggers', kind: 'Trigger', name: t[1], icon: t[2], n: crNum(c.total), state: c.run ? 'run' : 'ok', live: c.run > 0,
        note: 'Workflows that start this way.', rows: [['Workflows', crNum(c.total)], ['Running now', String(c.run)], ['Failing', String(c.fail)], ['Waiting for a person', String(c.wait)]],
        file: 'Workflows', sel: {}, hint: { trigger: t[0] }, ev: { k: 'trig', v: t[0] } }); });
    D.platforms.filter(function (p) { return p.state === 'on'; }).forEach(function (p) { var ch = D.channels[p.key] || {}; var msg = (ch.stats || []).filter(function (x) { return /today/i.test(x[0]); })[0];
      N({ id: 'chan:' + p.key, col: 0, grp: 'Channels', kind: 'Channel', name: p.name, icon: p.key === 'github' ? 'git' : 'chat', n: p.nums[0][0], state: 'ok', live: p.key === 'telegram' || p.key === 'slack',
        note: p.acct, rows: p.nums.map(function (x) { return [x[1].charAt(0).toUpperCase() + x[1].slice(1), x[0]]; }).concat(msg ? [[msg[0], String(msg[1])], ['', msg[2]]] : []),
        file: 'Channel', sel: { chan: p.key }, hint: {}, ev: { k: 'chan', v: p.key } }); });
    // 2. The work: each project, then its named workflows. The project box counts every workflow of the project.
    D.projects.forEach(function (p) { var c = byP[p[0]] || zero();
      N({ id: 'prj:' + p[0], col: 1, head: true, kind: 'Project', name: p[0], icon: 'folder', n: crNum(c.total), state: 'ok', live: false, sub: c.run + ' running' + (c.fail ? ' · ' + c.fail + ' failing' : '') + (c.wait ? ' · ' + c.wait + ' waiting' : ''),
        note: all ? 'Counted over all 3 sites.' : 'Every workflow of this project.', rows: [['Workflows', crNum(c.total)], ['Healthy', crNum(c.ok)], ['Running now', String(c.run)], ['Waiting for a person', String(c.wait)], ['Failing', String(c.fail)], ['Paused and drafts', String(c.pause + c.draft)]],
        file: 'Workflows', sel: {}, hint: { project: p[0] }, ev: { k: 'project', v: p[0] }, tags: { project: p[0] } });
      D.workflows.filter(function (w) { return w.project === p[0] && !gone[w.id]; }).forEach(function (w) { var Lv = D.live(w, sim); var st = Lv.state;
        N({ id: 'wf:' + w.id, col: 1, kind: 'Workflow', name: w.name, n: 'L' + w.level, state: st, live: !!Lv.moving, wf: w.id,
          note: Lv.now, rows: [['State', D.STATE[st].label], ['Level', w.level + ' · ' + D.levels[w.level - 1][2].toLowerCase()], ['Runs today', crNum(w.runsToday)], ['Finished well', w.ok], ['Cost a run', w.cost], ['Owner', D.person(w.owner).name]],
          file: 'Workflow', sel: { wf: w.id }, hint: {}, ev: { k: 'wf', v: w.id }, tags: { project: p[0] } }); });
    });
    // 3. Done by: the engine, the teams with their bots, and the machines of the coding agents.
    N({ id: 'engine', col: 2, grp: 'The engine', kind: 'Engine', name: 'The engine', icon: 'flow', n: String(sim.running), state: 'run', live: true, sub: 'runs every step',
      note: 'Plain steps and AI steps that no team owns run here.', rows: [['Running now', String(sim.running)], ['Runs today', crNum(sim.runsToday)], ['Failed today', String(sim.failedToday)], ['Step types', String(D.stepTypes.length)]],
      file: 'Runs', sel: {}, hint: { filter: 'running' }, ev: { k: 'engine', v: '' } });
    var bots = D.botsAll(S);
    D.teamsAll(S).forEach(function (t) { var mine = bots.filter(function (b) { return b.team === t.id; }); var held = D.holdsOf(t, S).length > 0; var cap = D.teamCap(t, S);
      var up = mine.filter(function (b) { return D.botState(b, S).key === 'awake'; }).length;
      N({ id: 'team:' + t.id, col: 2, grp: 'Teams', kind: 'Team', name: t.name, icon: 'bot', n: 'L' + t.level, state: held ? 'wait' : (up ? 'ok' : 'idle'), live: !held && up > 0, sub: held ? 'held · ' + mine.length + ' bots' : up + ' of ' + mine.length + ' awake',
        note: t.job, rows: [['Bots awake', up + ' of ' + mine.length], ['Budget', crMoney(t.spent) + ' of ' + crMoney(cap)], ['Mailbox', String(t.mail)], ['Wakes today', String(t.wakes)], ['Asked a person', String(t.asked)], ['Answers for it', D.person(t.owner).name]],
        bar: [cap ? Math.min(100, Math.round(t.spent / cap * 100)) : 0, held ? 'wait' : 'run'], file: 'Team', sel: { team: t.id }, hint: {}, ev: { k: 'team', v: t.id }, tags: { team: t.id, project: t.project },
        minis: mine.map(function (b) { var bs = D.botState(b, S); return { id: b.id, name: b.name, state: bs.key, label: bs.label, dot: bs.dot }; }) }); });
    D.machines.forEach(function (m) {
      N({ id: 'mach:' + m.id, col: 2, grp: 'Coding agents', kind: 'Machine', name: m.name, icon: m.icon || 'server', n: (m.stats[0] || [])[1] || '', state: m.state === 'ok' ? 'ok' : (m.state === 'off' ? 'off' : 'idle'), live: m.id === 'server', sub: m.load,
        note: m.sub, rows: m.stats.slice(0, 3).map(function (x) { return [x[0], x[1] + ' · ' + x[2]]; }).concat([['Agents', m.agents.join(', ')]]),
        file: 'Machine', sel: { machine: m.id }, hint: {}, ev: { k: 'machine', v: m.id } }); });
    // 4. Uses: the model providers that are on, the servers of the MCP hub, skills, knowledge and connections.
    D.providers.filter(function (p) { return p.on; }).forEach(function (p) {
      N({ id: 'prov:' + p.id, col: 3, grp: 'Models', kind: 'Model provider', name: p.name, icon: 'spark', n: crNum(p.calls), state: 'ok', live: p.id === 'anthropic', sub: p.models.length + ' models',
        note: p.address, rows: [['Spend this month', crMoney(p.spend)], ['Calls', crNum(p.calls)], ['Read from the cache', p.cache], ['Refusals', String(p.refusals)]].concat(p.models.slice(0, 2).map(function (m) { return [m[1], crNum(m[6]) + ' calls']; })),
        file: 'Provider', sel: { provider: p.id }, hint: {}, ev: { k: 'provider', v: p.id } }); });
    D.SERVERS.forEach(function (s) { var tn = D.toolsOf(s.id).length;
      N({ id: 'srv:' + s.id, col: 3, grp: 'MCP hub', kind: 'Hub server', name: s.name, icon: s.icon || 'server', n: String(tn), state: s.health === 'ok' ? 'ok' : (s.health === 'slow' ? 'warn' : 'fail'), live: s.health === 'ok' && s.side === 'in', slim: true,
        note: s.addr, rows: [['Tools', String(tn)], ['Answers in', s.p95 + ' (p95)'], ['Health', s.health === 'ok' ? 'Healthy' : (s.health === 'slow' ? 'Slow' : 'Does not answer')], ['Signed in', s.signed], ['Kind', s.kind + ' · ' + s.transport]],
        file: 'Server', sel: { server: s.id }, hint: {}, ev: { k: 'server', v: s.id } }); });
    N({ id: 'skills', col: 3, grp: 'Library', kind: 'Skills', name: 'Skills', icon: 'wand', n: String(D.SKILLS.length), state: 'ok', live: false, slim: true,
      note: 'Instructions a step loads when it needs them.', rows: [['Skills', String(D.SKILLS.length)], ['Tools in the library', String(D.TOOLS.length)], ['Step types', String(D.stepTypes.length)]].concat(D.SKILLS.slice(0, 2).map(function (s) { return [s.title, s.steps + ' steps']; })),
      file: 'Library', sel: {}, hint: {}, ev: { k: 'src', v: ['model'], label: 'Skills' } });
    N({ id: 'knowledge', col: 3, grp: 'Library', kind: 'Knowledge', name: 'Knowledge', icon: 'book', n: String(D.MEMS.length), state: 'ok', live: false, slim: true,
      note: 'What every run can read.', rows: D.MEMS.map(function (m) { return [m.name, m.count]; }),
      file: 'Knowledge', sel: {}, hint: {}, ev: { k: 'src', v: ['model'], label: 'Knowledge' } });
    var cBad = D.conns.filter(function (c) { return c.state === 'bad'; }); var cWarn = D.conns.filter(function (c) { return c.state === 'warn'; }); var cOk = D.conns.filter(function (c) { return c.state === 'ok'; });
    N({ id: 'conns', col: 3, grp: 'Library', kind: 'Connections', name: 'Connections', icon: 'plug', n: String(D.conns.length), state: cBad.length ? 'fail' : (cWarn.length ? 'warn' : 'ok'), live: false, slim: true,
      note: 'Keys and sign-ins to outside services, sealed.', rows: [['Connections', String(D.conns.length)], ['Healthy', String(cOk.length)]].concat(cWarn.map(function (c) { return ['Needs a look', c.name]; })).concat(cBad.map(function (c) { return ['Failing', c.name]; })),
      file: 'Settings', sel: {}, hint: { section: 'connections' }, ev: { k: 'src', v: ['conn'], label: 'Connections' } });
    // 5. Guarded by: the cards people answer, the levels, the budgets, the checks, the evals, and the people themselves.
    var held = D.teamsAll(S).filter(function (t) { return D.holdsOf(t, S).length > 0; }); var spend = sim.spend + sim.spendX; var pct = Math.min(100, Math.round(spend / sim.cap * 100));
    N({ id: 'decisions', col: 4, kind: 'Decisions', name: 'Decisions', icon: 'checkc', n: String(sim.waiting), state: sim.waiting ? 'wait' : 'ok', live: sim.waiting > 0, sub: sim.waiting ? 'wait for a person' : 'all answered',
      note: sim.waiting ? 'Oldest: ' + sim.cards[0].title : 'No card is open.', rows: [['Waiting now', String(sim.waiting)], ['Asked today', String(sim.asked)], ['Answered before', String(D.ANSWERED.length)], ['Expired', String(D.EXPIRED.length)]],
      file: 'Decisions', sel: {}, hint: {}, ev: { k: 'src', v: ['decision'], label: 'Decisions' } });
    N({ id: 'trust', col: 4, kind: 'Trust', name: 'Trust levels', icon: 'shield', n: String(D.Q.requests.length), state: 'ok', live: false, sub: 'ask to move up',
      note: 'How much a workflow may do alone.', rows: D.levels.map(function (l, i) { return [l[1] + ' · ' + l[2].toLowerCase(), crNum(sim.levels[i])]; }).concat([['Ask to move up', String(D.Q.requests.length)]]),
      file: 'Trust', sel: {}, hint: {}, ev: { k: 'src', v: ['trust'], label: 'Trust levels' } });
    N({ id: 'budget', col: 4, kind: 'Budgets', name: 'Budgets', icon: 'coin', n: pct + '%', state: held.length ? 'warn' : 'ok', live: true, sub: crMoney(spend) + ' of ' + crMoney(sim.cap),
      note: 'Calls stop at the limit.', rows: [['Spent this month', crMoney(spend)], ['Limit', crMoney(sim.cap)]].concat(D.Q.byModel.slice(0, 3).map(function (m) { return [m[0], crMoney(m[1])]; })).concat([['Teams held by a budget', String(held.length)]]),
      bar: [pct, pct > 90 ? 'wait' : 'run'], file: 'Trust', sel: {}, hint: {}, ev: { k: 'src', v: ['budget'], label: 'Budgets' } });
    var fNew = D.Q.findings.filter(function (f) { return f.seen === 'new'; }).length;
    N({ id: 'checks', col: 4, kind: 'Checks', name: 'Checks', icon: 'target', n: String(D.Q.findings.length), state: fNew ? 'fail' : 'ok', live: false, sub: fNew + ' new findings',
      note: 'Rules, verifiers and judges on every AI step.', rows: [['Findings', String(D.Q.findings.length)], ['New', String(fNew)], ['Runs failed today', String(sim.failedToday)], ['Check packs', String(D.Q.packs.length)]],
      file: 'Checks', sel: {}, hint: {}, ev: { k: 'src', v: ['check'], label: 'Checks' } });
    var cs = 0; var ps = 0; var worse = 0; D.Q.suites.forEach(function (s) { cs += s.cases; ps += s.pass; if (s.worse) { worse++; } });
    N({ id: 'evals', col: 4, kind: 'Evals', name: 'Evals', icon: 'beaker', n: (cs ? Math.round(ps / cs * 100) : 0) + '%', state: worse ? 'warn' : 'ok', live: false, sub: D.Q.suites.length + ' suites pass',
      note: 'Proof that every AI part still works.', rows: [['Suites', String(D.Q.suites.length)], ['Cases', crNum(cs)], ['Passing', crNum(ps)], ['Got worse', worse + (worse === 1 ? ' suite' : ' suites')]],
      file: 'Evals', sel: {}, hint: {}, ev: { k: 'src', v: ['check'], label: 'Evals' } });
    var ppl = D.people.concat(all ? D.others : []);
    N({ id: 'people', col: 4, kind: 'People', name: 'People', icon: 'users', n: String(ppl.length), state: 'ok', live: false, sub: ppl.filter(function (p) { return p.approver; }).length + ' may answer',
      note: 'Who made what and who answers.', rows: [['People', String(ppl.length)], ['May answer a card', String(ppl.filter(function (p) { return p.approver; }).length)], ['Make workflows', String(ppl.filter(function (p) { return p.maker; }).length)], ['Have a card waiting', String(ppl.filter(function (p) { return p.waiting > 0; }).length)]],
      file: 'People', sel: {}, hint: {}, ev: { k: 'src', v: ['decision'], label: 'People' } });
    // The lines. A line carries the state of the workflow or the thing at its left end.
    var inv = {}; Object.keys(D.TEAMWF).forEach(function (t) { inv[D.TEAMWF[t]] = t; });
    var usedTeam = {}; var usedMach = {}; var engineBusy = false;
    D.workflows.forEach(function (w) {
      var id = 'wf:' + w.id; if (!by[id]) { return; } var st = by[id].state; var tone = st === 'run' ? 'run' : (st === 'fail' ? 'fail' : (st === 'wait' ? 'wait' : 'idle'));
      var off = st === 'pause' || st === 'draft';
      L('trig:' + w.trig.kind, id, off ? 'idle' : (st === 'run' ? 'run' : 'idle'));
      if (w.trig.kind === 'chat' || w.trig.kind === 'signal') { String(w.trig.conn || '').toLowerCase().split(', ').forEach(function (c) { L('chan:' + c, id, st === 'run' ? 'run' : 'idle'); }); }
      var team = (CRWHO[w.id] || [])[0] || inv[w.id]; var agent = w.steps.some(function (s) { return s.kind === 'agent'; });
      if (team) { L(id, 'team:' + team, tone); if (st === 'run') { usedTeam[team] = true; } }
      if (agent) { D.machines.forEach(function (m) { if (D.tasks.some(function (t) { return t.wf === w.id && t.machine === m.id && t.state !== 'done'; })) { L(id, 'mach:' + m.id, m.id === 'server' ? tone : 'idle'); usedMach[m.id] = true; } }); }
      if (!team && !agent) { L(id, 'engine', tone); if (st === 'run') { engineBusy = true; } }
      if (st === 'wait') { L(id, 'decisions', 'wait'); }
      if (st === 'fail' && w.error && /check/i.test(w.error.step)) { L(id, 'checks', 'fail'); }
      if (st === 'fail' && w.trig.conn && /401|token|connection/i.test(w.error ? w.error.text : '')) { L(id, 'conns', 'fail'); }
    });
    L('engine', 'prov:anthropic', 'run'); L('engine', 'prov:openai', 'idle'); L('engine', 'srv:cms', 'run'); L('engine', 'srv:automation', 'run'); L('engine', 'srv:shop', 'warn'); L('engine', 'conns', 'idle');
    D.teamsAll(S).forEach(function (t) { var id = 'team:' + t.id; if (!by[id]) { return; } var st = by[id].state; var tone = st === 'wait' ? 'idle' : (usedTeam[t.id] ? 'run' : 'idle');
      L(id, 'prov:anthropic', tone); (CRUSE[t.id] || ['cms']).forEach(function (s) { var h = (by['srv:' + s] || {}).state; L(id, 'srv:' + s, h === 'warn' ? 'warn' : tone); });
      L(id, 'skills', 'idle'); L(id, 'knowledge', 'idle'); if (st === 'wait') { L(id, 'budget', 'wait'); } });
    D.machines.forEach(function (m) { if (m.state === 'off') { return; } var id = 'mach:' + m.id; L(id, 'srv:github', 'idle'); L(id, 'srv:automation', m.id === 'server' ? 'run' : 'idle'); if (m.id === 'server') { L(id, 'prov:anthropic', 'run'); } });
    D.providers.filter(function (p) { return p.on; }).forEach(function (p) { L('prov:' + p.id, 'budget', p.id === 'anthropic' ? 'run' : 'idle'); });
    D.SERVERS.forEach(function (s) { if (s.side === 'out') { L('srv:' + s.id, 'trust', 'idle'); } if (s.health === 'down') { L('srv:' + s.id, 'checks', 'fail'); } });
    L('skills', 'evals', 'idle'); L('knowledge', 'evals', 'idle'); L('conns', 'trust', 'idle');
    return { nodes: nodes, links: links, by: by, cols: [['Starts from', 'triggers and channels'], ['The work', 'projects and their workflows'], ['Done by', 'the engine, teams, coding agents'], ['Uses', 'models, the hub, the library'], ['Guarded by', 'people, levels, budgets']] };
  };
  // The boxes lit by a focus: everything up the lines and down the lines from the chosen ones.
  D.CR.lit = function (g, seeds) {
    var on = {}; var fw = {}; var bw = {};
    g.links.forEach(function (l) { (fw[l.a] = fw[l.a] || []).push(l.b); (bw[l.b] = bw[l.b] || []).push(l.a); });
    var walk = function (start, map) { var q = start.slice(); while (q.length) { var x = q.pop(); (map[x] || []).forEach(function (y) { if (!on[y]) { on[y] = true; q.push(y); } }); } };
    seeds.forEach(function (s) { on[s] = true; }); walk(seeds, fw); walk(seeds, bw);
    // A workflow lights its project, and a project lights its workflows.
    g.nodes.forEach(function (n) { if (n.col === 1 && !n.head && on[n.id] && n.tags.project) { on['prj:' + n.tags.project] = true; } });
    return on;
  };
  // Does an event belong to a thing of the map?
  D.CR.match = function (e, f) {
    if (!f) { return true; } var v = f.v;
    if (f.k === 'wf') { return e.wf === v; } if (f.k === 'project') { return e.project === v; } if (f.k === 'team') { return e.team === v; } if (f.k === 'bot') { return e.bot === v; }
    if (f.k === 'machine') { return e.machine === v; } if (f.k === 'provider') { return e.provider === v; } if (f.k === 'server') { return e.server === v; } if (f.k === 'trig') { return e.trig === v; }
    if (f.k === 'chan') { return e.chan === v || (e.chans || []).indexOf(v) >= 0; } if (f.k === 'engine') { return !e.team && !e.machine && e.k !== null; } if (f.k === 'src') { return v.indexOf(e.src) >= 0; }
    if (f.k === 'trace') { return e.trace === v; }
    return true;
  };
