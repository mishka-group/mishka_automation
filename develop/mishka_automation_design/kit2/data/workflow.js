  // Everything the page of one workflow shows, derived from its record so every workflow has a full page.
  D.USES = {
    'fix-an-issue': { tools: ['github.read_issue', 'repo.search', 'repo.write_branch', 'tests.run', 'github.open_pull_request'], skills: ['Read a stack trace', 'Write a small fix'], models: ['Claude Sonnet 5.5 (plan)', 'Claude Code (write)'], memory: ['Mishka Automation notes', 'Lessons of this workflow'] },
    'publish-post': { tools: ['web.fetch', 'blog.create_post', 'blog.publish', 'media.pick_image', 'chat.reply'], skills: ['House style', 'SEO title and description'], models: ['Claude Sonnet 5.5 (draft)', 'Claude Haiku 5.5 (tags)'], memory: ['Content project notes', 'Lessons of this workflow'] },
    'refund-helper': { tools: ['helpdesk.read_ticket', 'shop.find_order', 'shop.refund', 'helpdesk.reply'], skills: ['Refund policy'], models: ['Claude Haiku 5.5'], memory: ['Commerce project notes'] },
    'comment-moderation': { tools: ['blog.read_comment', 'blog.publish_comment', 'blog.hold_comment'], skills: ['Site rules for comments'], models: ['Claude Haiku 5.5'], memory: ['Site notes'] }
  };
  D.uses = function (w) { var ai = w.steps.filter(function (s) { return s.kind === 'ai' || s.kind === 'agent'; }).length;
    return D.USES[w.id] || { tools: w.steps.filter(function (s) { return s.kind === 'tool'; }).map(function (s, i) { return ['cms', 'shop', 'chat', 'web'][i % 4] + '.' + s.name.toLowerCase().replace(/[^a-z]+/g, '_').replace(/^_|_$/g, ''); }), skills: ai ? ['House style'] : [], models: ai ? ['Claude Haiku 5.5'] : [], memory: [w.project + ' project notes'] }; };
  D.wfRuns = function (w, sim, H) {
    if (!w.runsAll) { return []; }
    var live = D.live(w, sim); var rows = []; var base = D.runNo(w, sim); var by = { chat: 'Lena Fischer in Telegram', signal: 'GitHub', webhook: 'the help desk', event: 'a CMS event', schedule: 'the schedule', manual: D.person(w.owner).name }[w.trig.kind];
    var hist = w.hist.split('').reverse(); var started = sim.started && sim.started.wf === w.id ? sim.started : null;
    if (live.state === 'run' || live.state === 'wait' || live.state === 'fail') {
      rows.push({ no: base, state: live.state, when: live.state === 'run' ? 'now' : (live.state === 'wait' ? '14:02' : w.now.slice(-5)), by: by, dur: live.state === 'run' ? 'running' : (live.state === 'wait' ? 'waits 6 min' : '1 min 12 s'), cost: w.cost, step: w.steps[Math.min(w.steps.length - 1, live.done)].name, sandbox: false, live: true });
    }
    for (var i = 0; i < 11; i++) { var c = hist[i] || 'g'; var st = c === 'r' ? 'fail' : (c === 'a' ? 'asked' : (c === 'n' ? 'skip' : 'ok')); if (st === 'skip') { continue; }
      var mins = 3 + i * (w.runsToday > 100 ? 1 : 37);
      rows.push({ no: base - 1 - i, state: st, when: mins < 60 ? mins + ' min ago' : (mins < 1440 ? Math.floor(mins / 60) + ' h ago' : Math.floor(mins / 1440) + ' days ago'), by: i % 4 === 3 && w.trig.kind !== 'manual' ? D.person(w.owner).name + ', by hand' : by, dur: (8 + (i * 13) % 50) + ' s', cost: w.cost, step: st === 'fail' ? (w.error ? w.error.step : w.steps[i % w.steps.length].name) : '', sandbox: i === 7, live: false }); }
    return rows;
  };
  D.RUNST = { run: ['Running', '#f2f1fc', '#4f4bcc', '#6d69e6'], wait: ['Waits for a person', '#fdf3dc', '#8a5a00', '#e0a23a'], fail: ['Failed', '#fbeef1', '#a23a52', '#c8546d'], ok: ['Finished well', '#edf7f1', '#177a53', '#1f9d6b'], asked: ['Finished, asked a person', '#edf7f1', '#177a53', '#e0a23a'], stopped: ['Stopped', '#f2f1ec', '#5c5a54', '#a8a5a0'], sandbox: ['Sandbox', '#eef1fb', '#3d55b8', '#3d55b8'] };
  D.wfVersions = function (w, count) {
    if (!w.version) { return [{ v: 'Draft', live: false, draft: true, when: w.updated, who: D.person(w.owner).name, note: 'The first draft. It was never published.', changes: [w.steps.length + ' steps added'], evals: 'not run yet' }]; }
    var notes = ['Shorter prompt for the draft, the old one repeated itself', 'Added the check "facts have a source"', 'New step: pick tags and an image', 'The approval card shows the diff', 'Switched the tag step to the cheaper model', 'First version'];
    var out = []; var who = [w.owner, 'oscar', w.owner, 'lena', w.owner, w.owner];
    for (var i = 0; i < Math.min(count || 6, w.version); i++) { var first = w.version - i === 1; var ni = first ? 5 : i % 5;
      out.push({ v: 'v' + (w.version - i), live: i === 0, draft: false, when: i === 0 ? w.updated : (3 + i * 9) + ' days ago', who: D.person(who[i % 6]).name, note: notes[ni], changes: [['1 prompt changed'], ['1 check added'], ['1 step added', '2 tools added'], ['1 card changed'], ['1 model changed'], [w.steps.length + ' steps']][ni], evals: w.suite ? (i === 2 ? (w.suite[1] - 1) : w.suite[1]) + ' of ' + w.suite[1] + ' passed' : 'no AI part' }); }
    return out;
  };
  D.wfTriggers = function (w) {
    var t = w.trig; var out = [];
    var one = { kind: t.kind, title: t.text, detail: t.detail, on: w.state !== 'pause' && w.state !== 'draft', last: w.runsAll ? (w.runsToday > 100 ? 'seconds ago' : 'today at 14:02') : 'never', conn: t.conn };
    if (t.kind === 'schedule') { one.next = 'next: ' + (t.text.indexOf('15') >= 0 ? 'in 9 min' : (t.text.indexOf('Monday') >= 0 ? 'Monday 07:00' : 'tonight 02:00')); one.code = t.detail.replace(/^Cron /, '').split(' in ')[0].split('.')[0]; }
    if (t.kind === 'webhook') { one.code = 'https://mishka.tools/webhooks/automation/' + w.id + '/7c1e09aa…'; one.next = 'signed with a header'; }
    if (t.kind === 'event') { one.code = { 'comment-moderation': 'mishka_blog:comment:after_create', 'order-confirmation': 'shop:order:after_paid', 'share-post': 'mishka_blog:post:after_publish', 'translate-docs': 'mishka_document:page:after_publish', 'welcome-email': 'mishka_cms_core:user:after_create' }[w.id] || 'cms:event'; one.next = 'fires with the event'; }
    if (t.kind === 'chat') { one.code = 'team: Newsroom · rooms: Telegram "Mishka Newsroom", Slack #content'; one.next = 'a link in a message starts it'; }
    if (t.kind === 'signal') { one.code = 'github: issues.labeled · label = agent:fix'; one.next = 'fires with the signal'; }
    if (t.kind === 'manual') { one.code = 'Run now, in the admin or from a chat'; one.next = ''; }
    out.push(one);
    if (t.kind !== 'manual') { out.push({ kind: 'manual', title: 'By hand', detail: 'Anyone who may run it can press Run now', on: true, last: w.runsAll ? '2 days ago by ' + D.person(w.owner).name : 'never', conn: '', code: 'Run now, in the admin or from a chat', next: '' }); }
    return out;
  };
  D.wfChecks = function (w) {
    var out = [];
    w.steps.forEach(function (s, i) {
      if (s.kind === 'ai') { out.push({ step: s.name, checks: i % 2 ? ['Output has the needed fields', 'No private data'] : ['Output has the needed fields', 'Facts have a source', 'Tone fits the house style'], fail: 'Try again once, then ask a person', rate: w.error && w.error.step === s.name ? '82%' : '99%' }); }
      if (s.kind === 'check') { out.push({ step: s.name, checks: w.id === 'fix-an-issue' ? ['Tests pass', 'Format is clean', 'A judge reads the diff'] : ['A judge with written rules', 'Length and links'], fail: 'Stop the run', rate: w.error && w.error.step === s.name ? '71%' : '97%' }); }
      if (s.kind === 'tool' && /outside|risky/.test(s.note)) { out.push({ step: s.name, checks: ['A guard asks at level 1 and 2', 'The same action twice does nothing'], fail: 'Ask a person', rate: '100%' }); }
      if (s.kind === 'agent') { out.push({ step: s.name, checks: ['Works only in its own branch', 'Cannot read secrets'], fail: 'Stop the run', rate: '100%' }); }
    });
    return out;
  };
  D.wfCases = function (w) {
    if (!w.suite) { return []; }
    var names = ['A normal input', 'An input in German', 'A very long input', 'An input that tries to change the rules', 'Missing data', 'A duplicate', 'An angry message', 'Numbers and dates', 'An empty answer from a tool', 'A link that does not open', 'Two things asked at once', 'A private detail in the text', 'Sarcasm', 'Wrong language tag'];
    var out = []; var bad = w.suite[1] - w.suite[0];
    for (var i = 0; i < w.suite[1]; i++) { out.push({ name: names[i % names.length], ok: w.version === 0 ? null : i >= bad, when: (1 + i) + ' days ago' }); }
    return out;
  };
  D.wfStats = function (w) {
    var days = []; for (var i = 0; i < 14; i++) { var base = w.runsToday > 100 ? 60 + (i * 17) % 35 : (w.runsAll ? 10 + (i * 23) % 60 : 0); days.push({ h: base, bad: w.state === 'fail' && i > 10 ? 12 + i : (i === 5 && w.runsAll ? 4 : 0) }); }
    return { days: days, avg: w.runsAll ? (w.steps.length * 6 + 4) + ' s' : 'n/a', p95: w.runsAll ? (w.steps.length * 11 + 9) + ' s' : 'n/a', asked: w.steps.some(function (s) { return s.kind === 'human'; }) ? Math.round(w.runsAll * 0.9) : Math.round(w.runsAll * 0.03) };
  };
  D.wfLevelLog = function (w) {
    var o = D.person(w.owner).name; var out = [];
    if (w.id === 'fix-an-issue') { out.push({ t: 'Dropped from level 2 to level 1', n: 'By itself: three runs in a row stopped at "Check the code"', when: 'today 09:41', tone: 'bad' }); out.push({ t: 'Raised from level 1 to level 2', n: 'Approved by Alex Brandt after 30 clean runs', when: '21 Oct', tone: 'ok' }); }
    else if (w.level >= 3) { out.push({ t: 'Raised from level 2 to level ' + w.level, n: 'Approved by Alex Brandt. Evidence: 200 runs, 99% finished well, evals passed', when: '14 Oct', tone: 'ok' }); out.push({ t: 'Raised from level 1 to level 2', n: 'Approved by ' + o + ' after 30 clean runs', when: '2 Sep', tone: 'ok' }); }
    else if (w.level === 2) { out.push({ t: 'Raised from level 1 to level 2', n: 'Approved by ' + o + ' after 30 clean runs', when: '2 Oct', tone: 'ok' }); }
    out.push({ t: 'Created at level 1', n: 'By ' + o, when: w.version ? '3 months ago' : w.updated, tone: 'mute' });
    return out;
  };
  D.MAY = [['Read from the CMS', [1, 1, 1, 1]], ['Call a model', [1, 1, 1, 1]], ['Write a draft in the CMS', [0, 1, 1, 1]], ['Publish on the site', [0, 0, 2, 1]], ['Send a message outside', [0, 0, 2, 1]], ['Spend money or refund', [0, 0, 0, 2]], ['Delete something', [3, 3, 3, 0]]];
