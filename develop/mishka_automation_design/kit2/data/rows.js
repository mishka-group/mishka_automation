  // One row of a workflow as lists and cards show it, with its live state.
  D.NOWFG = { fail: '#a23a52', wait: '#8a5a00', run: '#4f4bcc', ok: '#177a53', pause: '#6f6d68', draft: '#6f6d68' };
  D.row = function (w, sim, H) {
    var L = D.live(w, sim); var s = D.STATE[L.state]; var o = H.av(D.person(w.owner).name);
    var cur = L.state === 'fail' ? H.R : (L.state === 'wait' ? H.A : (L.state === 'pause' || L.state === 'draft' ? H.N : H.I));
    return { id: w.id, name: w.name, project: w.project, trig: w.trig.text, steps: w.steps.length, where: w.trig.text + ' · ' + w.steps.length + ' steps', lv: H.lv(w.level), lvText: 'L' + w.level, level: w.level,
      st: L.state, state: s.label, stBg: s.bg, stFg: s.fg, dot: s.dot, dotAn: L.moving ? 'mk-pulse-i 1.8s infinite' : 'none', moving: L.moving,
      pipe: H.pipeX(L.done, w.steps.length, cur, L.moving), done: L.done, now: L.now, nowFg: D.NOWFG[L.state], hist: H.hist(w.hist), ok: w.ok, okFg: L.state === 'fail' ? '#a23a52' : '#17161a', cost: w.cost,
      ownName: o.name, ownI: o.i, ownBg: o.bg, ownFg: o.fg, ownFirst: o.name.split(' ')[0], go: H.go({ wf: w.id }), goRun: H.go({ wf: w.id, run: 'latest' }), goTrust: H.go({ wf: w.id }, { tab: 'trust' }), goEdit: H.go({ wf: w.id }) };
  };
  D.SAMPLE = {
    'publish-post': [['url', 'https://example.org/why-multi-site'], ['language', 'en']], 'fix-an-issue': [['issue', 'mishka-group/mishka_cms_core#412']], 'refund-helper': [['ticket', '88213']], 'comment-moderation': [['comment_id', '90412']],
    'nightly-cve': [['repositories', 'all']], 'order-confirmation': [['order', '20431']], 'share-post': [['post', 'release-notes-0-0-5']], 'weekly-audit': [['site', 'mishka.tools']], 'stock-sync': [['warehouse', 'main']]
  };
  D.F.runNow = function (H, w) {
    return { title: 'Run "' + w.name + '" now', sub: 'It starts by hand, as you, with the input below.', icon: 'play', w: 640, submit: 'Start the run', busy: 'Starting…',
      note: w.level === 1 ? 'Level 1: it asks before every action.' : (w.level === 4 ? 'Level 4: it runs alone and reports after.' : 'Level ' + w.level + ': it asks before outside actions it is unsure about.'),
      fields: [
        { k: 'input', label: 'Input', kind: 'kv', val: D.SAMPLE[w.id] || [['input', '']], phA: 'name', phB: 'value', addText: 'Add a value', help: 'The names come from the trigger of the workflow. A missing value stops the run at its first step.' },
        { k: 'sandbox', label: 'Run it in the sandbox', kind: 'toggle', val: w.state === 'draft', note: 'Real input, but every outside action is only written down. Nothing is published, sent or paid.' },
        { k: 'why', label: 'Why (shown on the run)', kind: 'text', span: 2, ph: 'Checking the fix of this morning', len: 120 }
      ],
      done: function (v) { H.put({ sel: { wf: w.id, run: 'latest' }, started: { wf: w.id, at: H.T, sandbox: !!v.sandbox } }); H.toast((v.sandbox ? 'A sandbox run of "' : 'A run of "') + w.name + '" started.', { href: 'Run.dc.html', linkText: 'Follow it' }); } };
  };
