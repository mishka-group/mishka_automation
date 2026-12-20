  // ===== shared runtime: build.py pastes this into every page class =====
  // One clock and one small store are shared by all pages (sessionStorage + BroadcastChannel),
  // so a thing pressed on one page is known on the next, and live numbers agree everywhere.
  componentDidMount() {
    var self = this;
    this._last = 0; this._vis = true; this._y = 300;
    try { this._io = new IntersectionObserver(function (es) { self._vis = es[es.length - 1].isIntersecting; }); this._io.observe(document.documentElement); } catch (e) {}
    this._act = function (e) { self._last = Date.now(); if (e && typeof e.clientY === 'number') { self._y = e.clientY; } };
    ['pointerdown', 'pointermove', 'keydown', 'wheel'].forEach(function (n) { try { window.addEventListener(n, self._act, { passive: true }); } catch (e) {} });
    this._tick = setInterval(function () {
      var h = window.innerHeight || 0;
      var fill = h > 200 && h < DESIGN_H - 40;
      if (self._vis && (fill || Date.now() - self._last < 45000)) { self.setState({ t: Date.now() }); }
    }, 1000);
    try { this._bc = new BroadcastChannel('mk-automation'); this._bc.onmessage = function () { self.forceUpdate(); }; } catch (e) {}
  }
  componentWillUnmount() {
    var self = this;
    clearInterval(this._tick);
    ['pointerdown', 'pointermove', 'keydown', 'wheel'].forEach(function (n) { try { window.removeEventListener(n, self._act); } catch (e) {} });
    try { if (this._io) { this._io.disconnect(); } if (this._bc) { this._bc.close(); } } catch (e) {}
  }
  store() {
    try { var raw = sessionStorage.getItem(STORE_KEY); if (raw) { return JSON.parse(raw); } } catch (e) {}
    return this._mem || {};
  }
  put(patch) {
    var s = this.store(); var o = {};
    Object.keys(s).forEach(function (k) { o[k] = s[k]; });
    Object.keys(patch).forEach(function (k) {
      var v = patch[k];
      if (v && typeof v === 'object' && !Array.isArray(v) && o[k] && typeof o[k] === 'object' && !Array.isArray(o[k])) { o[k] = Object.assign({}, o[k], v); } else { o[k] = v; }
    });
    this._mem = o;
    try { sessionStorage.setItem(STORE_KEY, JSON.stringify(o)); } catch (e) {}
    try { if (this._bc) { this._bc.postMessage(1); } } catch (e) {}
    this.forceUpdate();
  }
  toast(text, opts) {
    var self = this; opts = opts || {};
    var id = (this._tid = (this._tid || 0) + 1);
    var list = ((this.state || {}).toasts || []).concat([{ id: id, text: text, tone: opts.tone || 'ok', undo: opts.undo || null, undoText: opts.undoText || 'Undo', href: opts.href || '', go: opts.go || null, linkText: opts.linkText || '' }]).slice(-4);
    this.setState({ toasts: list });
    setTimeout(function () { self.setState({ toasts: ((self.state || {}).toasts || []).filter(function (x) { return x.id !== id; }) }); }, opts.ms || (opts.undo ? 8000 : 5000));
  }
  nav(page, D, sim) {
    var self = this; var S = this.store(); var P = this.icons();
    var out = function (label) { return function () { self.toast(label + ' is a page of the CMS admin. This design draws Automation only.', { tone: 'info' }); }; };
    var link = function (label, icon) { return { link: true, label: label, icon: P[icon], go: out(label) }; };
    var G = S.groups || {};
    var isOpen = function (label) { return G[label] === undefined ? label !== 'Runtime' : !!G[label]; };
    var group = function (label, n) { var open = isOpen(label);
      return { group: true, label: label, n: n, open: open, folded: !open, rot: open ? '0deg' : '-90deg', toggle: function () { var o = {}; o[label] = !open; self.put({ groups: o }); } }; };
    var items = [link('Home', 'home')];
    var sect = function (label, rows) { items.push(group(label, rows.length)); if (isOpen(label)) { items = items.concat(rows); } };
    sect('Runtime', [link('Sites', 'pin'), link('Components', 'bolt'), link('Layouts', 'layout'), link('Error Pages', 'warn'), link('Pages', 'doc'), link('Media', 'photo'), link('Stylesheets', 'brush'), link('JS Hooks', 'code'), link('Translations', 'lang'), link('Redirects', 'link')]);
    sect('Account', [link('Users', 'user'), link('Permissions', 'shield')]);
    var closed = !!S.navClosed;
    var auto = [{ parent: true, label: 'Automation', icon: P.flow, open: !closed, rot: closed ? '-90deg' : '0deg', toggle: function () { self.put({ navClosed: !closed }); } }];
    if (!closed) {
      var N = S.nav || {};
      MENU.forEach(function (m) {
        var key = m[0]; var kids = m[5] || []; var on = key === page;
        var inside = kids.some(function (k) { return k[0] === page; });
        var open = N[key] === undefined ? (on || inside) : !!N[key];
        var wfN = sim.total;
        var count = m[3] === 'waiting' ? String(sim.waiting) : (m[3] === 'workflows' ? wfN.toLocaleString('en-US') : (m[3] || ''));
        var hot = !!m[4] && sim.waiting > 0;
        auto.push({ child: true, label: m[1], href: m[2] + '.dc.html', cur: m[2] + '.dc.html' === PAGE_FILE, fg: on ? '#4f4bcc' : (inside ? '#17161a' : '#5c5a54'), bg: on ? '#f2f1fc' : 'transparent', fw: on ? 800 : (inside ? 700 : 600), rail: on || inside ? '#5b57d6' : '#e6e4de',
          hasCount: !!count && count !== '0', count: count, cBg: hot ? '#fdf3dc' : '#eceae4', cFg: hot ? '#8a5a00' : '#3a382f',
          hasKids: kids.length > 0, kRot: open ? '0deg' : '-90deg', kOpen: open, kToggle: function () { var o = {}; o[key] = !open; self.put({ nav: o }); } });
        if (open) { kids.forEach(function (k) { var kon = k[0] === page;
          auto.push({ sub: true, label: k[1], href: k[2] + '.dc.html', cur: k[2] + '.dc.html' === PAGE_FILE, fg: kon ? '#4f4bcc' : '#6f6d68', bg: kon ? '#f2f1fc' : 'transparent', fw: kon ? 800 : 600, dot: kon ? '#5b57d6' : '#cfcdc6' }); }); }
      });
    }
    sect('Plugins', [link('Blog', 'book'), link('Documents', 'docs'), link('Migration', 'swap')].concat(auto));
    return { nav: items, navSettings: out('Settings of the CMS') };
  }
  site(sim) {
    var self = this; var st = this.state || {}; var S0 = this.store();
    var cur = S0.site || 'mishka';
    // The counts of the switch and of the master band follow what was created and archived, like every other total.
    var g = S0.archived || {}; var gk = Object.keys(g).filter(function (x) { return g[x]; }); var fm = function (n) { return n.toLocaleString('en-US'); };
    var nShop = 318 - gk.filter(function (x) { return x.indexOf('shop-') === 0; }).length; var nDocs = 54 - gk.filter(function (x) { return x.indexOf('docs-') === 0; }).length; var nMine = sim.total - (cur === 'all' ? nShop + nDocs : 0);
    var S = [['all', 'All sites', '3 sites, seen as master', fm(nMine + nShop + nDocs)], ['mishka', 'mishka.tools', 'the company site', fm(nMine)], ['shop', 'shop.mishka.tools', 'the store', fm(nShop)], ['docs', 'docs.mishka.tools', 'the product docs', fm(nDocs)]];
    var name = S.filter(function (s) { return s[0] === cur; })[0][1];
    var pick = function (id, label) { return function () { self.put({ site: id }); self.setState({ pop: null }); self.toast(id === 'all' ? 'Master view: all 3 sites. Tables gain a Site column.' : 'Now showing ' + label + '.', { tone: 'info' }); }; };
    return { siteName: name, siteIsAll: cur === 'all', siteKey: cur, siteAllText: 'All 3 sites: ' + S[0][3] + ' workflows. Tables gain a Site column. To change something, open its site.',
      siteChips: S.slice(1).map(function (s) { return { name: s[1], n: s[3], pick: pick(s[0], s[1]) }; }),
      siteOpen: st.pop === 'site', siteToggle: function () { self.setState({ pop: st.pop === 'site' ? null : 'site' }); },
      sites: S.map(function (s) { var on = s[0] === cur; return { name: s[1], sub: s[2], n: s[3], bg: on ? '#f2f1fc' : 'transparent', dot: on ? '#5b57d6' : '#cfcdc6', pick: pick(s[0], s[1]) }; }) };
  }
  header(H, D, sim) {
    var self = this; var st = this.state || {}; var q = st.hq || ''; var P = this.icons();
    var res = q.length > 0 ? D.search(q) : [];
    var bell = D.bell(sim).map(function (b) { return { t: b.t, n: b.n, time: b.time, dot: b.dot, href: b.file + '.dc.html', go: function () { if (b.sel) { self.put({ sel: b.sel, hint: { v: {} }, selAt: Date.now() }); } self.setState({ pop: null }); } }; });
    return {
      hq: q, qSet: function (e) { self.setState({ hq: e.target.value, pop: e.target.value ? 'search' : null }); },
      qOpen: st.pop === 'search' && q.length > 0, qEmpty: q.length > 0 && !res.length, qText: '"' + q + '"',
      qRes: res.map(function (r) { return { kind: r.kind, name: r.name, sub: r.sub, href: r.file + '.dc.html', icon: P[r.icon] || P.flow, go: function () { if (r.sel) { self.put({ sel: r.sel, hint: { v: {} }, selAt: Date.now() }); } self.setState({ hq: '', pop: null }); } }; }),
      bellOpen: st.pop === 'bell', bellToggle: function () { self.setState({ pop: st.pop === 'bell' ? null : 'bell' }); }, bell: bell, bellN: String(sim.waiting), bellHot: sim.waiting > 0,
      meOpen: st.pop === 'me', meToggle: function () { self.setState({ pop: st.pop === 'me' ? null : 'me' }); },
      meProfile: function () { self.put({ sel: { person: 'alex' }, hint: { v: {} }, selAt: Date.now() }); self.setState({ pop: null }); },
      meReset: function () { try { sessionStorage.removeItem(STORE_KEY); } catch (e) {} self._mem = {}; self.setState({ pop: null, frozen: false }); self.toast('The sample data is back to its first state.', { tone: 'info' }); try { if (self._bc) { self._bc.postMessage(1); } } catch (e) {} },
      meOut: function () { self.setState({ pop: null }); self.toast('Signing out belongs to the CMS admin. This design draws Automation only.', { tone: 'info' }); },
      popAny: !!st.pop, popClose: function () { self.setState({ pop: null }); },
      theme: function () { self.toast('Dark mode follows the admin theme tokens. This design is drawn in light.', { tone: 'info' }); },
      liveOn: !st.frozen, livePaused: !!st.frozen, liveText: st.frozen ? 'Paused' : 'Live', liveWait: st.frozen ? (function (nw) { return nw === 1 ? '1 change waits' : nw + ' changes wait'; })(Math.max(1, Math.floor((Date.now() - st.frozen) / 3000))) : '', liveDot: st.frozen ? '#e0a23a' : '#1f9d6b', liveAnim: st.frozen ? 'none' : 'mk-pulse 2s infinite',
      liveToggle: function () { var now = Date.now(); if (st.frozen) { var s = self.store(); self.put({ t0: (s.t0 || now) + (now - st.frozen) }); self.setState({ frozen: false, t: now }); self.toast('Live again. The page caught up.', { tone: 'ok' }); } else { self.setState({ frozen: now }); } }
    };
  }
  formVals(H) {
    var self = this; var st = this.state || {}; var f = st.form; var P = this.icons();
    if (!f || !H.forms[f.id]) { return { open: false, fields: [], tabs: [], hasTabs: false }; }
    var def = H.forms[f.id]; var fv = st.fv || {}; var fe = st.fe || {}; var tab = st.ftab || 0; var busy = !!st.fbusy;
    var all = def.fields || [];
    var clean = function (o) { var n = {}; Object.keys(o).forEach(function (k) { if (k.indexOf('#') < 0) { n[k] = o[k]; } }); return n; };
    var passes = function (x, vals) { if (!x.when) { return true; } var v = vals[x.when.k]; return x.when.is !== undefined ? v === x.when.is : (x.when.in || []).indexOf(v) >= 0; };
    var tabs = (def.tabs || []).map(function (t, i) { var on = i === tab; var bad = all.some(function (x) { return (x.tab || 0) === i && fe[x.k]; });
      return { label: t, fg: on ? '#17161a' : '#6f6d68', line: on ? '#5b57d6' : 'transparent', fw: on ? 800 : 600, bad: bad, pick: function () { self.setState({ ftab: i }); } }; });
    var set = function (k, v) { var o = Object.assign({}, (self.state || {}).fv || {}); o[k] = v; var e = Object.assign({}, (self.state || {}).fe || {}); delete e[k]; self.setState({ fv: o, fe: e }); };
    var LEVELS = [[1, 'Level 1', 'Asks every time'], [2, 'Level 2', 'Asks before outside actions'], [3, 'Level 3', 'Asks only when unsure'], [4, 'Level 4', 'Runs alone, reports after']];
    var fields = all.filter(function (x) { return (!(def.tabs || []).length || (x.tab || 0) === tab) && passes(x, fv); }).map(function (x) {
      var kind = x.kind || 'text'; var v = fv[x.k]; var err = fe[x.k] || '';
      var short = ['text', 'num', 'select', 'secret'].indexOf(kind) >= 0;
      var hp = typeof x.help === 'function' ? x.help(fv) : x.help; var o = { label: x.label || '', help: hp || '', hasHelp: !!hp, req: !!x.req, err: err, hasErr: !!err, col: 'span ' + (x.span || (short ? 1 : 2)), ph: x.ph || '', unit: x.unit || '', hasUnit: !!x.unit, bd: err ? '#d98a9a' : '#e2e0d9',
        value: v === undefined || v === null ? '' : v, text: (typeof x.text === 'function' ? x.text(fv) : x.text) || '', rows: x.rows || 3,
        isTitle: kind === 'title', isField: kind !== 'title', isText: kind === 'text', isNum: kind === 'num', isArea: kind === 'area', isCode: kind === 'code', isSelect: kind === 'select', isSeg: kind === 'seg', isCards: kind === 'cards', isMulti: kind === 'multi', isToggle: kind === 'toggle', isSecret: kind === 'secret', isLevel: kind === 'level', isInfo: kind === 'info', isKv: kind === 'kv', isPicker: kind === 'picker',
        hasLabel: !!x.label && ['title', 'toggle', 'info'].indexOf(kind) < 0,
        set: function (e) { set(x.k, e.target.value); } };
      if (kind === 'select') { o.opts = (x.opts || []).map(function (p) { return typeof p === 'string' ? { v: p, label: p } : { v: p[0], label: p[1] }; }); }
      if (kind === 'seg' || kind === 'cards' || kind === 'level') {
        var src = kind === 'level' ? LEVELS : (x.opts || []);
        o.grid = 'repeat(' + (x.cols || (kind === 'level' ? 4 : Math.min(src.length, 3))) + ', minmax(0, 1fr))';
        o.opts = src.map(function (p) { var id = typeof p === 'string' ? p : p[0]; var on = v === id; var locked = kind === 'level' && x.max && id > x.max;
          return { label: typeof p === 'string' ? p : p[1], note: locked ? 'Needs evidence first' : (p[2] || ''), hasNote: !!(p[2] || locked), icon: P[p[3]] || '', hasIcon: !!p[3], bd: on ? '#5b57d6' : '#e2e0d9', bg: on ? '#faf9ff' : (locked ? '#f7f6f3' : '#ffffff'), fg: locked ? '#a8a5a0' : '#17161a', ring: on ? '5px solid #5b57d6' : '2px solid #cfcdc6', sBg: on ? '#ffffff' : 'transparent', sFg: on ? '#17161a' : '#5c5a54', sSh: on ? '0 1px 2px rgba(30,28,24,0.08)' : 'none',
            pick: function () { if (locked) { self.toast('Level ' + id + ' opens after enough runs finish well. Ask for it on the Trust tab.', { tone: 'info' }); return; } set(x.k, id); } }; });
      }
      if (kind === 'multi') { var arr = Array.isArray(v) ? v : [];
        o.opts = (x.opts || []).map(function (p) { var id = typeof p === 'string' ? p : p[0]; var on = arr.indexOf(id) >= 0;
          return { label: typeof p === 'string' ? p : p[1], bd: on ? '#5b57d6' : '#e2e0d9', bg: on ? '#f2f1fc' : '#ffffff', fg: on ? '#4f4bcc' : '#3a382f', mark: on ? '✓ ' : '', pick: function () { set(x.k, on ? arr.filter(function (z) { return z !== id; }) : arr.concat([id])); } }; }); }
      if (kind === 'picker') { // a long list to search, filter, page and tick: its own view state lives in fv under "<key>#" and is never saved
        var ui = fv[x.k + '#'] || {}; var pq = ui.q || ''; var srcSel = ui.s || ''; var onlyR = !!ui.r; var per = x.per || 20; var picked = Array.isArray(v) ? v : [];
        var all0 = typeof x.items === 'function' ? x.items(fv) : (x.items || []);
        var setUi = function (p) { set(x.k + '#', Object.assign({}, ((self.state || {}).fv || {})[x.k + '#'] || {}, p)); };
        var hay = function (it) { return (it.name + ' ' + (it.desc || '') + ' ' + (it.src || '')).toLowerCase(); };
        var byText = all0.filter(function (it) { return (!onlyR || it.read) && (!pq || hay(it).indexOf(pq.toLowerCase()) >= 0); });
        var hit = byText.filter(function (it) { return !srcSel || it.src === srcSel; });
        var pages = Math.max(1, Math.ceil(hit.length / per)); var pg = Math.min(ui.p || 0, pages - 1);
        var srcs = []; all0.forEach(function (it) { if (it.src && srcs.indexOf(it.src) < 0) { srcs.push(it.src); } });
        o.pq = pq; o.ph = x.ph || 'Search'; o.setQ = function (e) { setUi({ q: e.target.value, p: 0 }); };
        o.hasReads = !!x.reads; o.rOn = onlyR; o.rBd = onlyR ? '#5b57d6' : '#e2e0d9'; o.rBg = onlyR ? '#f2f1fc' : '#ffffff'; o.rFg = onlyR ? '#4f4bcc' : '#3a382f'; o.rMark = onlyR ? '✓ ' : ''; o.rFlip = function () { setUi({ r: !onlyR, p: 0 }); };
        o.hasSrc = srcs.length > 1; o.srcChips = [{ label: 'All', n: byText.length, on: !srcSel, pick: function () { setUi({ s: '', p: 0 }); } }].concat(srcs.map(function (s) { return { label: s, n: byText.filter(function (it) { return it.src === s; }).length, on: srcSel === s, pick: function () { setUi({ s: srcSel === s ? '' : s, p: 0 }); } }; })).filter(function (c) { return c.n > 0 || c.on; }).map(function (c) { return Object.assign(c, { bd: c.on ? '#5b57d6' : '#e2e0d9', bg: c.on ? '#f2f1fc' : '#ffffff', fg: c.on ? '#4f4bcc' : '#3a382f', nFg: c.on ? '#4f4bcc' : '#6f6d68' }); });
        o.rows = hit.slice(pg * per, pg * per + per).map(function (it) { var on = picked.indexOf(it.id) >= 0;
          return { name: it.name, desc: it.desc || '', hasDesc: !!it.desc, src: it.src || '', hasSrc: !!it.src && !x.hideSrc, hasRisk: !!it.rl, rl: it.rl || '', rbg: it.rbg || '#f2f1ec', rfg: it.rfg || '#5c5a54', mono: x.plain ? 'inherit' : "'JetBrains Mono', monospace", fw: x.plain ? 700 : 600, bd: on ? '#c3c1f0' : '#f0efea', bg: on ? '#faf9ff' : '#ffffff', boxBg: on ? '#5b57d6' : '#ffffff', boxBd: on ? '#5b57d6' : '#cfcdc6', tick: on, pick: function () { set(x.k, on ? picked.filter(function (z) { return z !== it.id; }) : picked.concat([it.id])); } }; });
        o.hasRows = o.rows.length > 0; o.none = o.rows.length === 0; o.noneTitle = all0.length ? 'Nothing matches' : (x.emptyTitle || 'Nothing to pick'); o.noneText = all0.length ? 'Try other words' + (srcSel ? ', or all sources' : '') + (onlyR ? ', or turn off "Only reads"' : '') + '.' : (x.emptyText || '');
        o.hasClearQ = !!(pq || srcSel || onlyR) && all0.length > 0; o.clearQ = function () { setUi({ q: '', s: '', r: false, p: 0 }); };
        o.range = hit.length ? (pg * per + 1) + ' to ' + Math.min(hit.length, pg * per + per) + ' of ' + hit.length : '0 found'; o.hasPager = pages > 1; o.pageText = 'Page ' + (pg + 1) + ' of ' + pages;
        o.prev = function () { if (pg > 0) { setUi({ p: pg - 1 }); } }; o.next = function () { if (pg < pages - 1) { setUi({ p: pg + 1 }); } }; o.prevOp = pg > 0 ? '1' : '0.4'; o.nextOp = pg < pages - 1 ? '1' : '0.4';
        var noun = x.noun || 'tool'; o.pickedText = picked.length + ' picked'; o.hasPicked = picked.length > 0; o.noPicked = picked.length === 0; o.noneYet = x.noneYet || ('No ' + noun + ' picked yet. Press one to add it.');
        o.picked = picked.map(function (id) { var it = all0.filter(function (z) { return z.id === id; })[0]; return { name: it ? it.name : id, off: !it, bg: it ? '#f2f1fc' : '#fdf3dc', fg: it ? '#4f4bcc' : '#8a5a00', title: it ? 'Take it off' : 'Not offered here now: take it off', label: 'Take off ' + (it ? it.name : id), drop: function () { set(x.k, picked.filter(function (z) { return z !== id; })); } }; });
        o.clear = function () { set(x.k, []); }; }
      if (kind === 'toggle') { o.on = !!v; o.knob = v ? '18px' : '2px'; o.track = v ? '#5b57d6' : '#d6d3cb'; o.note = x.note || ''; o.flip = function () { set(x.k, !v); }; }
      if (kind === 'kv') { var rows = Array.isArray(v) ? v : [];
        o.phA = x.phA || 'name'; o.phB = x.phB || 'value';
        o.pairs = rows.map(function (r, i) { var edit = function (j) { return function (e) { var n = rows.map(function (z) { return z.slice(); }); n[i][j] = e.target.value; set(x.k, n); }; };
          return { a: r[0], b: r[1], setA: edit(0), setB: edit(1), del: function () { set(x.k, rows.filter(function (z, j) { return j !== i; })); } }; });
        o.add = function () { set(x.k, rows.concat([['', '']])); }; o.addText = x.addText || 'Add a row'; }
      if (kind === 'info') { o.iBg = x.tone === 'warn' ? '#fdf8ea' : '#f7f6f3'; o.iBd = x.tone === 'warn' ? '#f3e3b8' : '#ecebe6'; o.iFg = x.tone === 'warn' ? '#6b4a00' : '#5c5a54'; }
      return o;
    });
    var submit = function () {
      var vals = clean((self.state || {}).fv || {}); var errs = {};
      all.forEach(function (x) {
        if (!passes(x, vals) || x.kind === 'title' || x.kind === 'info') { return; }
        var v = vals[x.k]; var empty = v === undefined || v === null || v === '' || (Array.isArray(v) && !v.length);
        if (x.req && empty) { errs[x.k] = x.reqText || 'This is needed.'; return; }
        if (empty) { return; }
        if (x.len && String(v).length > x.len) { errs[x.k] = 'At most ' + x.len + ' characters.'; }
        if (x.kind === 'num') { var n = Number(v); if (isNaN(n)) { errs[x.k] = 'A number is needed.'; } else if (x.min !== undefined && n < x.min) { errs[x.k] = 'At least ' + x.min + (x.unit ? ' ' + x.unit : '') + '.'; } else if (x.max !== undefined && n > x.max) { errs[x.k] = 'At most ' + x.max + (x.unit ? ' ' + x.unit : '') + '.'; } }
        if (x.check) { var m = x.check(v, vals); if (m) { errs[x.k] = m; } }
      });
      var bad = all.filter(function (x) { return errs[x.k]; });
      if (bad.length) { self.setState({ fe: errs, ftab: bad[0].tab || 0 }); return; }
      self.setState({ fbusy: true });
      setTimeout(function () { self.setState({ form: null, fbusy: false, fv: {}, fe: {}, ftab: 0 }); if (def.done) { def.done(vals, f.init || {}); } }, 700);
    };
    var nErr = Object.keys(fe).length;
    var last = !(def.tabs || []).length || tab === def.tabs.length - 1;
    return { open: true, title: def.title, sub: def.sub || '', icon: P[def.icon || 'edit'], w: (def.w || 760) + 'px', tabs: tabs, hasTabs: tabs.length > 0, fields: fields,
      note: def.note || '', hasNote: !!def.note, submit: submit, submitText: busy ? (def.busy || 'Saving…') : def.submit || 'Save', busy: busy, idle: !busy, btnOp: busy ? '0.7' : '1',
      hasErr: nErr > 0, errText: nErr === 1 ? 'One field needs a look.' : nErr + ' fields need a look.',
      hasNext: !last, next: function () { self.setState({ ftab: tab + 1 }); }, hasBack: (def.tabs || []).length > 0 && tab > 0, back: function () { self.setState({ ftab: tab - 1 }); },
      close: function () { if (busy) { return; } var shut = function () { self.setState({ form: null, fv: {}, fe: {}, ftab: 0 }); };
        if (st.fv0 !== undefined && JSON.stringify(clean(fv)) !== st.fv0) { self.setState({ cf: { title: 'Discard your changes?', text: 'What you changed in "' + def.title + '" is not saved yet.', ok: 'Discard', cancelText: 'Keep editing', tone: 'danger', then: shut }, cfText: '', cfErr: '' }); } else { shut(); } } };
  }
  drawerVals(H) {
    var self = this; var st = this.state || {}; var d = st.dr; var P = this.icons();
    if (!d) { return { open: false, sections: [], actions: [], chips: [] }; }
    var TONE = { ok: ['#edf7f1', '#177a53', '#1f9d6b'], warn: ['#fdf3dc', '#8a5a00', '#e0a23a'], bad: ['#fbeef1', '#a23a52', '#c8546d'], info: ['#f2f1fc', '#4f4bcc', '#6d69e6'], mute: ['#f2f1ec', '#5c5a54', '#a8a5a0'] };
    var close = function () { self.setState({ dr: null }); };
    var sections = (d.sections || []).map(function (s) {
      var o = { t: s.t || '', hasT: !!s.t, isRows: !!s.rows, isText: !!s.text, isCode: !!s.code, isList: !!s.list, isBars: !!s.bars, isChips: !!s.chips, isTable: !!s.table, isNote: !!s.note };
      if (s.rows) { o.rows = s.rows.map(function (r) { return { k: r[0], v: r[1], ff: r[2] === 'mono' ? "'JetBrains Mono', monospace" : 'inherit' }; }); }
      if (s.text) { o.text = s.text; }
      if (s.code) { o.code = s.code; o.codeTitle = s.codeTitle || ''; o.hasCodeTitle = !!s.codeTitle; o.copy = function () { try { if (navigator.clipboard) { navigator.clipboard.writeText(s.code); } } catch (e) {} self.toast('Copied.', { tone: 'info', ms: 2000 }); }; }
      if (s.list) { o.list = s.list.map(function (r) { var t = TONE[r.tone || 'mute']; return { t: r.t, n: r.n || '', hasN: !!r.n, r: r.r || '', hasR: !!r.r, dot: t[2] }; }); }
      if (s.bars) { o.bars = s.bars.map(function (b) { return { k: b[0], v: b[1], pct: b[2] + '%', bg: b[3] || '#5b57d6' }; }); }
      if (s.chips) { o.chips = s.chips; }
      if (s.table) { o.grid = s.table.grid || 'repeat(' + s.table.cols.length + ', minmax(0, 1fr))'; o.heads = s.table.cols; o.cells = [].concat.apply([], s.table.rows).map(function (c) { var cell = typeof c === 'string' ? { t: c } : (c || {});
        return { t: cell.t || '', fg: cell.fg || '#3a382f', acts: (cell.acts || []).map(function (a) { return { label: a.label, fg: a.danger ? '#a23a52' : '#3a382f', bd: a.danger ? '#f0d5dc' : '#ecebe6', run: function () { if (a.do) { a.do(); } } }; }) }; }); }
      if (s.note) { var n = TONE[s.tone || 'mute']; o.note = s.note; o.nBg = n[0]; o.nFg = n[1]; }
      return o;
    });
    var actions = (d.actions || []).map(function (a) { var prim = a.kind === 'primary'; var danger = a.kind === 'danger';
      return { label: a.label, isLink: !!a.file, isBtn: !a.file, href: a.file ? a.file + '.dc.html' : '', bg: prim ? 'linear-gradient(140deg,#625ee0,#4f4bcc)' : '#ffffff', fg: prim ? '#ffffff' : (danger ? '#a23a52' : '#3a382f'), bd: prim ? 'transparent' : (danger ? '#f0d5dc' : '#ecebe6'),
        run: function () { if (a.sel) { self.put({ sel: a.sel, hint: { v: a.hint || {} }, selAt: Date.now() }); } if (a.keep !== true) { close(); } if (a.do) { a.do(); } } }; });
    var tone = TONE[d.tone || 'info'];
    return { open: true, title: d.title, sub: d.sub || '', hasSub: !!d.sub, icon: P[d.icon || 'doc'], tile: tone[0], ink: tone[1], chips: (d.chips || []).map(function (c) { var t = TONE[c[1] || 'mute']; return { t: c[0], bg: t[0], fg: t[1] }; }), sections: sections, actions: actions, hasActions: actions.length > 0, close: close };
  }
  confirmVals() {
    var self = this; var st = this.state || {}; var c = st.cf;
    if (!c) { return { open: false }; }
    var danger = c.tone === 'danger';
    var close = function () { self.setState({ cf: null, cfText: '', cfErr: '' }); };
    return { open: true, title: c.title, text: c.text || '', ok: c.ok || 'Yes', okBg: danger ? '#b3445c' : 'linear-gradient(140deg,#625ee0,#4f4bcc)', hasReason: !!c.reason, reasonLabel: (c.reason || {}).label || '', reasonPh: (c.reason || {}).ph || '', reasonVal: st.cfText || '',
      setReason: function (e) { self.setState({ cfText: e.target.value, cfErr: '' }); }, err: st.cfErr || '', hasErr: !!st.cfErr, cancel: close, cancelText: c.cancelText || 'Cancel', oneLine: !!(c.reason && c.reason.must), manyLines: !!(c.reason && !c.reason.must),
      go: function () { var t = (self.state || {}).cfText || ''; if (c.reason && c.reason.must && t.trim() !== c.reason.must) { self.setState({ cfErr: 'Type "' + c.reason.must + '" exactly as it is written.' }); return; }
        if (c.reason && c.reason.req && !t.trim()) { self.setState({ cfErr: 'Please say why, in a few words.' }); return; } close(); if (c.then) { c.then(t); } } };
  }
  renderVals() {
    var self = this; var st = this.state || {}; var S = this.store();
    var RESERVED = { form: 1, fv: 1, fv0: 1, fe: 1, ftab: 1, fbusy: 1, dr: 1, cf: 1, cfText: 1, cfErr: 1, toasts: 1, hq: 1, seenAt: 1 };
    if (!S.t0) { S.t0 = Date.now(); this._mem = S; try { sessionStorage.setItem(STORE_KEY, JSON.stringify(S)); } catch (e) {} }
    var T = Math.max(0, Math.floor(((st.frozen || Date.now()) - S.t0) / 1000));
    var D = this._D || (this._D = this.makeData());
    var sim = D.sim(T, S);
    var G = '#1f9d6b', A = '#e0a23a', R = '#c8546d', N = '#e4e2dc', I = '#6d69e6';
    var tall = (window.innerHeight || 0) > 1300;
    var H = {
      T: T, S: S, st: st, sim: sim, G: G, A: A, R: R, N: N, I: I, P: this.icons(), forms: {},
      set: function (o) { Object.keys(o || {}).forEach(function (k) { if (RESERVED[k]) { throw new Error('a page must not use the state name "' + k + '": the shared chrome owns it'); } }); self.setState(o); },
      val: function (k, d) { return st[k] === undefined ? d : st[k]; },
      put: function (p) { self.put(p); },
      sel: function (k, d) { return (S.sel && S.sel[k]) || d; },
      go: function (sel, hint) { return function () { var at = Date.now(); self.setState({ seenAt: at }); self.put({ sel: sel || {}, hint: { v: hint || {} }, selAt: at }); }; },
      pick: function (stateKey, hintKey, def, fromSel) {
        var fresh = S.selAt && S.selAt !== st.seenAt;
        if (!fresh) { return st[stateKey] === undefined ? def : st[stateKey]; }
        if (!self._adopt) { self._adopt = {}; setTimeout(function () { var o = self._adopt || {}; self._adopt = null; o.seenAt = S.selAt; self.setState(o); }, 0); }
        var hv = fromSel ? (S.sel || {}) : ((S.hint && S.hint.v) || {}); var v = hv[hintKey] !== undefined && hv[hintKey] !== null ? hv[hintKey] : def;
        self._adopt[stateKey] = v; return v; },
      toast: function (t, o) { self.toast(t, o); },
      say: function (t, o) { return function () { self.toast(t, o); }; },
      form: function (id, init) { return function () { var def = H.forms[id]; if (!def) { return; } var fv = {}; (def.fields || []).forEach(function (x) { if (x.val !== undefined) { fv[x.k] = x.val; } }); Object.assign(fv, init || {}); self.setState({ form: { id: id, init: init || {} }, fv: fv, fv0: JSON.stringify(fv), fe: {}, ftab: 0, fbusy: false, dr: null, pop: null }); }; },
      drawer: function (def) { return function () { self.setState({ dr: def, pop: null }); }; },
      ask: function (def) { return function () { self.setState({ cf: def, cfText: '', cfErr: '', pop: null }); }; },
      load: function (key, ms) { var o = Object.assign({}, (self.state || {}).ld || {}); o[key] = true; self.setState({ ld: o }); setTimeout(function () { var p = Object.assign({}, (self.state || {}).ld || {}); delete p[key]; self.setState({ ld: p }); }, ms || 700); },
      ld: function (key) { return !!(st.ld || {})[key]; },
      seg: function (key, items, def, onPick) { if (RESERVED[key]) { throw new Error('a page must not use the state name "' + key + '": the shared chrome owns it'); } var cur = st[key] === undefined ? def : st[key];
        return items.map(function (it) { var id = typeof it === 'string' ? it : it[0]; var on = id === cur; var n = typeof it === 'string' ? '' : (it[2] === undefined ? '' : String(it[2]));
          return { label: typeof it === 'string' ? it : it[1], n: n, hasN: n !== '', on: on, bg: on ? '#ffffff' : 'transparent', fg: on ? '#17161a' : '#5c5a54', sh: on ? '0 1px 2px rgba(30,28,24,0.08)' : 'none', line: on ? '#5b57d6' : 'transparent', fw: on ? 800 : 600, nBg: on ? '#eeedfb' : '#eceae4', nFg: on ? '#4f4bcc' : '#5c5a54',
            pick: function () { var o = {}; o[key] = id; self.setState(o); if (onPick) { onPick(id); } } }; }); },
      lv: function (n) { return [1, 2, 3, 4].map(function (i) { return i <= n ? (n === 4 ? '#17161a' : '#5b57d6') : '#e4e2dc'; }); },
      pipeX: function (done, total, cur, moving) { var o = []; for (var i = 0; i < total; i++) { var c = i === done; o.push({ bg: i < done ? G : (c ? cur : N), img: c && moving ? 'repeating-linear-gradient(45deg, rgba(255,255,255,0.38) 0, rgba(255,255,255,0.38) 5px, transparent 5px, transparent 10px)' : 'none', an: c && moving ? 'mk-stripes .8s linear infinite' : 'none' }); } return o; },
      flip: function (n) { var e = Math.floor(n) % 2 === 0; return { even: e, odd: !e }; },
      pipe: function (done, total, cur) { var o = []; for (var i = 0; i < total; i++) { o.push(i < done ? G : (i === done ? cur : N)); } return o; },
      hist: function (s) { return s.split('').map(function (c) { return c === 'g' ? G : (c === 'a' ? A : (c === 'r' ? R : N)); }); },
      av: function (name) { var C = [['#eeedfb', '#4f4bcc'], ['#e9f6ef', '#177a53'], ['#fbf0e3', '#8a5a00'], ['#eef1fb', '#3d55b8'], ['#fbeef1', '#a23a52'], ['#f2f1ec', '#5c5a54']]; var n = 0; for (var i = 0; i < name.length; i++) { n = (n * 31 + name.charCodeAt(i)) % 997; } var c = C[n % C.length]; var parts = name.split(' '); return { name: name, i: (parts[0].charAt(0) + (parts[1] ? parts[1].charAt(0) : '')).toUpperCase(), bg: c[0], fg: c[1] }; },
      money: function (n, d) { return '$' + Number(n).toFixed(d === undefined ? 2 : d).replace(/\B(?=(\d{3})+(?!\d))/g, ','); },
      num: function (n) { return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ','); },
      ago: function (s) { s = Math.max(0, Math.round(s)); return s < 5 ? 'just now' : (s < 60 ? s + ' s ago' : (s < 3600 ? Math.floor(s / 60) + ' min ago' : Math.floor(s / 3600) + ' h ago')); },
      dur: function (s) { s = Math.max(0, Math.round(s)); return s < 60 ? s + ' s' : Math.floor(s / 60) + ' min ' + (s % 60 < 10 ? '0' : '') + (s % 60) + ' s'; },
      left: function (s) { s = Math.max(0, Math.round(s)); return s < 60 ? s + ' s' : (s < 3600 ? Math.ceil(s / 60) + ' min' : Math.floor(s / 3600) + ' h ' + Math.floor((s % 3600) / 60) + ' min'); }
    };
    if (sim.newCard && !this._c6) { this._c6 = true; setTimeout(function () { self.toast('A new decision waits: use this teaser for "Release notes 0.0.5"?', { tone: 'warn', href: 'Decisions.dc.html', linkText: 'Open it', go: function () { self.put({ sel: { card: 'c6' }, hint: { v: {} }, selAt: Date.now() }); }, ms: 7000 }); }, 0); }
    var pageVals = this.page(st, H, D) || {};
    this._H = H;
    var v = Object.assign({}, this.site(sim), this.nav(PAGE_TAB, D, sim), this.header(H, D, sim));
    v.fm = this.formVals(H); v.dr = this.drawerVals(H); v.cf = this.confirmVals(); v.evalGo = H.go({ suite: EVAL_SUITE });
    var TT = { ok: ['#1f9d6b', '#4fd39f'], warn: ['#e0a23a', '#f0b453'], err: ['#c8546d', '#f08aa0'], info: ['#6d69e6', '#a5a1ff'] };
    v.toasts = (st.toasts || []).map(function (t) { var c = TT[t.tone] || TT.ok; return { text: t.text, dot: c[0], hasUndo: !!t.undo, undoText: t.undoText, undo: function () { self.setState({ toasts: ((self.state || {}).toasts || []).filter(function (x) { return x.id !== t.id; }) }); if (t.undo) { t.undo(); } }, hasLink: !!t.href, href: t.href, linkText: t.linkText, go: t.go || function () {}, lc: c[1] }; });
    v.hasToasts = v.toasts.length > 0;
    v.anyOverlay = v.fm.open || v.dr.open || v.cf.open;
    v.ovAlign = tall ? 'flex-start' : 'center';
    v.ovPad = tall ? Math.max(24, (this._y || 300) - 240) + 'px' : '0px';
    v.ovMaxH = tall ? '860px' : 'calc(100vh - 64px)';
    v.toastBottom = tall ? 'auto' : '22px';
    v.toastTop = tall ? Math.max(24, (this._y || 300) + 80) + 'px' : 'auto';
    // The chrome reads its values from "sh", so a page value with the same name can never break it.
    var out = Object.assign({}, v, pageVals); out.sh = v;
    return out;
  }
