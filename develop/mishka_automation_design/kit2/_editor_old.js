
class Component extends DCLogic {
  renderVals() {
    var self = this;
    var st = this.state || {};
    var P = {
      bolt: 'M13 2L4 14h7l-1 8 9-12h-7z',
      globe: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18',
      spark: 'M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8zM19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z',
      check: 'M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6zM8.5 12l2.5 2.5 4.5-5',
      user: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0',
      doc: 'M7 3h7l5 5v13H7zM14 3v5h5',
      branch: 'M6 3v18M18 21v-6a4 4 0 0 0-4-4H6',
      data: 'M4 6c0-1.7 3.6-3 8-3s8 1.3 8 3-3.6 3-8 3-8-1.3-8-3zM4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3',
      cal: 'M5 6h14v14H5zM5 10h14M9 4v4M15 4v4',
      link: 'M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1',
      chat: 'M4 5h16v11H9l-5 4z',
      list: 'M4 6h10M4 12h16M4 18h7',
      loop: 'M4 12a8 8 0 0 1 14-5.3L20 9M20 4v5h-5M20 12a8 8 0 0 1-14 5.3L4 15M4 20v-5h5',
      clock: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM12 7v5l3 2',
      code: 'M8 8l-4 4 4 4M16 8l4 4-4 4M13.5 5l-3 14',
      send: 'M4 12l16-8-6 16-3-7z',
      book: 'M12 6c-2-1.5-5-2-8-1.5v13c3-.5 6 0 8 1.5 2-1.5 5-2 8-1.5v-13c-3-.5-6 0-8 1.5zM12 6v13',
      plug: 'M9 3v5M15 3v5M6 8h12v3a6 6 0 0 1-12 0zM12 17v4'
    };
    var TONE = { trigger: ['#e9f6ef', '#177a53'], action: ['#f2f1ec', '#5c5a54'], ai: ['#eeedfb', '#4f4bcc'], checks: ['#eef1fb', '#3d55b8'], human: ['#fdf3dc', '#8a5a00'], cms: ['#fbf0e3', '#8a5a00'] };
    var RISK = { read: ['Read', '#edf7f1', '#177a53'], change: ['Change', '#f2f1fc', '#4f4bcc'], outside: ['Outside action', '#fdf3dc', '#8a5a00'] };
    var TOOLS = {
      'knowledge.search': ['Knowledge · notes of this site', 'read'], 'blog.read_posts': ['Mishka Blog · CMS tool', 'read'], 'blog.read_tags': ['Mishka Blog · CMS tool', 'read'],
      'blog.create_post': ['Mishka Blog · saves a draft', 'change'], 'media.upload': ['Core · media library', 'change'], 'web.fetch': ['Model provider · server tool', 'read'],
      'github.create_issue': ['MCP server · GitHub', 'outside'], 'telegram.send_message': ['Plugin · Telegram', 'outside'], 'slack.post_message': ['Plugin · Slack', 'outside']
    };
    var SKILLS = {
      'mishka-blog-style': 'Titles, structure and tone of the Mishka blog', 'humanizer': 'Plain sentences, no filler', 'seo-meta': 'Meta description and keywords',
      'brand-voice': 'How Mishka talks to developers', 'seo-outline': 'Headings that answer real questions', 'fact-check': 'Every claim needs a source in the page'
    };
    var DEF = {
      trigger: { name: 'A URL arrives', kind: 'Trigger', tone: 'trigger', icon: 'bolt', sub: 'Telegram · button · MCP', instr: 'Starts when someone sends a link to the Editor bot, presses "Draft from URL" in the Blog, or an MCP client calls start_run.', fields: [{ k: 'Starts as', v: 'The person who sent it', note: 'their permissions' }], uses: ['nothing'], gives: ['url', 'sender'], guard: 'runs alone', why: 'A trigger changes nothing.', ok: 1 },
      fetch: { name: 'Fetch the page', kind: 'Action', tone: 'action', icon: 'globe', sub: 'http.request · 2 retries', instr: 'Requests the page and keeps the title and the readable text.', fields: [{ k: 'Address', v: 'trigger.url', note: 'from the trigger' }, { k: 'Timeout', v: '20 s', note: '' }], uses: ['trigger.url'], gives: ['title', 'text'], guard: 'runs alone', why: 'It only reads a public page.', ok: 1 },
      research: { name: 'Research and outline', kind: 'AI agent', tone: 'ai', icon: 'spark', model: 'Sonnet 5.5', tools: ['knowledge.search', 'blog.read_posts', 'web.fetch'], skills: ['brand-voice', 'seo-outline'], instr: 'Read the page, search our notes and posts, and return an outline with sources.', prompt: 'Read the page below and search our notes and posts for what we already said about this topic.\nReturn an outline with 5 to 7 headings. Under each heading list the facts to use, each with its source.\nIf the page is thin, say so. Do not pad.', fields: [{ k: 'Model', v: 'Claude Sonnet 5.5', note: 'about $0.03 a run' }, { k: 'If it fails', v: 'Claude Opus 5.5', note: 'fallback' }], uses: ['fetch.title', 'fetch.text'], gives: ['outline', 'sources'], guard: 'runs alone', why: 'All its tools only read.', reads: 'Site notes', writes: 'Nothing', ok: 1 },
      write: { name: 'Write the draft', kind: 'AI agent', tone: 'ai', icon: 'spark', model: 'Opus 5.5', tools: ['blog.create_post', 'media.upload', 'blog.read_tags'], skills: ['mishka-blog-style', 'humanizer', 'seo-meta'], instr: 'Write the post from the outline in our blog style, with facts from the sources only. Save it as a draft.', prompt: 'Write a blog post from the outline, in our house style.\nUse only facts that appear in the sources. Add no numbers or names of your own.\nKeep it under 1,200 words. Save it as a draft and return the post id.', fields: [{ k: 'Model', v: 'Claude Opus 5.5', note: 'about $0.11 a run' }, { k: 'If it fails', v: 'Claude Sonnet 5.5', note: 'fallback' }, { k: 'Runs on', v: 'The server', note: 'or your machine' }], uses: ['research.outline', 'research.sources'], gives: ['post_id', 'title', 'excerpt'], guard: 'runs alone', why: 'It saves a draft, which can be undone. Publishing sits behind the approval.', reads: 'Site notes, workflow lessons', writes: 'Run notes', ok: 1 },
      checks: { name: 'Check the draft', kind: 'Checks', tone: 'checks', icon: 'check', sub: 'Standard · judge on Sonnet 5.5', instr: 'Runs the content checks. A failed check sends the findings back to the writer.', fields: [{ k: 'Profile', v: 'Standard', note: '3 checks' }], uses: ['write.post_id'], gives: ['findings', 'score'], guard: 'runs alone', why: 'Checks only read.', ok: 1 },
      approve: { name: 'Approve the post', kind: 'Decision', tone: 'human', icon: 'user', sub: 'Editors · expires in 1 h', instr: 'Asks an editor: publish this post? The card shows the draft, the sources and the check results.', fields: [{ k: 'Who may answer', v: 'Blog · publish', note: 'permission' }, { k: 'If nobody answers', v: 'Take the "expired" pipe', note: '1 h' }], uses: ['write.post_id', 'checks.score'], gives: ['answer', 'notes'], guard: 'always a person', why: 'A decision card is never answered by an agent.', ok: 2 },
      publish: { name: 'Publish on the blog', kind: 'CMS action', tone: 'cms', icon: 'doc', sub: 'blog.publish_post · as the approver', instr: 'Publishes the draft as the editor who approved it, so the Blog permissions and plugins act as usual.', fields: [{ k: 'Action', v: 'blog.publish_post', note: 'Mishka Blog' }], uses: ['write.post_id', 'approve.answer'], gives: ['url'], guard: 'asks first, already answered', why: 'Publishing is a public change. The approval before it is that answer.', ok: 0 },
      share: { name: 'Share to the channel', kind: 'Action', tone: 'action', icon: 'send', sub: 'only if sharing is on', instr: 'Sends the link to the Telegram channel. Skipped when sharing is off for this site.', fields: [{ k: 'Only if', v: 'settings.share_new_posts', note: 'condition' }, { k: 'Connection', v: 'Mishka news', note: 'Telegram' }], uses: ['publish.url'], gives: ['message_id'], guard: 'asks first, already answered', why: 'An outside action, covered by the same approval.', ok: 0 },
      notify: { name: 'Tell the sender', kind: 'Action', tone: 'action', icon: 'chat', sub: 'reply in the same chat', instr: 'Answers the person who sent the URL with the editor’s notes.', fields: [{ k: 'Reply in', v: 'The chat that asked', note: 'write-back' }], uses: ['approve.notes', 'trigger.sender'], gives: ['sent'], guard: 'runs alone', why: 'It answers the person who started the run.', ok: 0 },
      learn: { name: 'Save what was learned', kind: 'Action', tone: 'trigger', icon: 'data', sub: 'knowledge.save · this workflow', instr: 'Stores the outcome and the editor’s changes. A nightly job turns repeated corrections into a lesson that a person approves.', fields: [], uses: ['approve.answer'], gives: ['note_id'], guard: 'runs alone', why: 'It writes only to this workflow’s own notes.', ok: 0 }
    };
    var W = 262;
    var HOME = [
      { id: 'collect', name: 'Collect', mode: 'order', x: 26, y: 26, steps: ['trigger', 'fetch'] },
      { id: 'writeg', name: 'Write', mode: 'order', x: 398, y: 26, steps: ['research', 'write', 'checks'], note: 'Checks fail: redo "Write", at most 2 times' },
      { id: 'decide', name: 'Decide', mode: 'order', x: 398, y: 372, steps: ['approve'] },
      { id: 'pub', name: 'Publish', mode: 'order', x: 26, y: 560, steps: ['publish', 'share'] },
      { id: 'back', name: 'Send back', mode: 'order', x: 398, y: 600, steps: ['notify'] },
      { id: 'learng', name: 'Learn', mode: 'order', x: 212, y: 860, steps: ['learn'] }
    ];
    var PIPES = [
      { from: 'collect', to: 'writeg' }, { from: 'writeg', to: 'decide' },
      { from: 'decide', to: 'pub', label: 'If approved', tone: 'ok' }, { from: 'decide', to: 'back', label: 'If rejected or expired', tone: 'no' }, { from: 'decide', to: 'writeg', label: 'Redo, max 2', tone: 'loop', back: true },
      { from: 'pub', to: 'learng' }, { from: 'back', to: 'learng' }
    ];
    var groups = st.groups || HOME;
    var extra = st.extra || {};
    var selStep = st.sel || 'write';
    var selGroup = st.grp || 'writeg';
    var rail = st.rail || 'step';
    var sub = st.sub || 'setup';
    var lib = st.lib || 'steps';
    var showRun = st.run !== false;
    var pol = st.pol || {};
    var added = st.added || {};
    var removed = st.removed || {};
    var def = function (id) { return DEF[id] || extra[id]; };
    var hOf = function (g) { return 47 + g.steps.length * 50 + (g.note ? 32 : 0) + 52; };
    var setGroups = function (fn, more) { var next = groups.map(function (g) { return Object.assign({}, g, { steps: g.steps.slice() }); }); fn(next); self.setState(Object.assign({ groups: next }, more || {})); };
    var dropInto = function (gid) {
      var d = self.dragging; self.dragging = null; if (!d) { return; }
      if (d.step) { setGroups(function (gs) { gs.forEach(function (g) { g.steps = g.steps.filter(function (s) { return s !== d.step; }); }); gs.filter(function (g) { return g.id === gid; })[0].steps.push(d.step); }, { sel: d.step, rail: 'step' }); }
      if (d.type) {
        var id = 'n' + Object.keys(extra).length + '_' + gid;
        var e = Object.assign({}, extra); e[id] = { name: d.type.name, kind: d.type.kind, tone: d.type.tone, icon: d.type.icon, sub: 'new · not set up yet', instr: 'A new "' + d.type.name + '" step. Fill in its setup.', fields: [], uses: ['choose a value'], gives: ['result'], guard: 'runs alone', why: 'Nothing is set yet.', ok: 0, model: d.type.ai ? 'Sonnet 5.5' : null, tools: [], skills: [] };
        setGroups(function (gs) { gs.filter(function (g) { return g.id === gid; })[0].steps.push(id); }, { extra: e, sel: id, rail: 'step', sub: 'setup' });
      }
    };
    var toolsOf = function (id) { var d = def(id); var gone = removed[id + ':tools'] || []; return (d.tools || []).concat(added[id + ':tools'] || []).filter(function (n) { return gone.indexOf(n) < 0; }); };
    var skillsOf = function (id) { var d = def(id); var gone = removed[id + ':skills'] || []; return (d.skills || []).concat(added[id + ':skills'] || []).filter(function (n) { return gone.indexOf(n) < 0; }); };
    var polOf = function (sid, name) { return pol[sid + ':' + name] || (TOOLS[name][1] === 'outside' ? 'ask' : 'alone'); };
    var DOT = ['#cfcdc6', '#1f9d6b', '#d99a1c'];
    var viewGroups = groups.map(function (g) {
      var on = rail === 'group' && g.id === selGroup;
      return {
        l: g.x + 'px', t: g.y + 'px', name: g.name, mode: g.mode === 'order' ? 'in order' : (g.mode === 'same' ? 'at the same time' : 'for each item'),
        bd: on ? '#8b87ea' : '#e0ded7', sh: on ? '0 0 0 3px rgba(91,87,214,0.14)' : '0 4px 14px rgba(30,28,24,0.07)', head: on ? '#f2f1fc' : '#faf9f6',
        hasNote: !!g.note, note: g.note || '',
        pick: function () { self.setState({ grp: g.id, rail: 'group' }); },
        grab: function (e) { self.moving = { id: g.id, dx: e.clientX - g.x, dy: e.clientY - g.y }; },
        over: function (e) { e.preventDefault(); },
        drop: function (e) { e.preventDefault(); dropInto(g.id); },
        steps: g.steps.map(function (id) {
          var d = def(id); var on2 = rail === 'step' && id === selStep; var tl = toolsOf(id).length; var sk = skillsOf(id).length;
          return { name: d.name, icon: P[d.icon], tile: TONE[d.tone][0], ink: TONE[d.tone][1],
            sub: d.model ? d.model + ' · ' + tl + ' tools · ' + sk + ' skills' : d.sub,
            bd: on2 ? '#8b87ea' : '#ecebe6', bg: on2 ? '#faf9ff' : '#ffffff', dot: showRun ? DOT[d.ok || 0] : 'transparent',
            pick: function () { self.setState({ sel: id, rail: 'step' }); },
            drag: function () { self.dragging = { step: id }; } };
        })
      };
    });
    var segs = []; var ports = []; var labels = [];
    var byId = {}; groups.forEach(function (g) { byId[g.id] = g; });
    PIPES.forEach(function (p) {
      var a = byId[p.from]; var b = byId[p.to]; if (!a || !b) { return; }
      var col = p.tone === 'ok' ? '#1f9d6b' : (p.tone === 'no' ? '#c8546d' : (p.tone === 'loop' ? '#e0a23a' : '#8a877f'));
      var seg = function (x1, y1, x2, y2) { segs.push({ l: Math.min(x1, x2) + 'px', t: Math.min(y1, y2) + 'px', w: (Math.abs(x2 - x1) + 3) + 'px', h: (Math.abs(y2 - y1) + 3) + 'px', bg: col }); };
      var below = b.y > a.y + hOf(a) - 20;
      var x1, y1, x2, y2, lx, ly;
      if (p.back) {
        x1 = a.x + W; y1 = a.y + 24; x2 = b.x + W; y2 = b.y + 24; var xr = Math.max(a.x, b.x) + W + 50;
        seg(x1, y1, xr, y1); seg(xr, y1, xr, y2); seg(xr, y2, x2, y2); lx = xr - 46; ly = Math.round((y1 + y2) / 2) - 12;
      } else if (below) {
        x1 = a.x + W / 2; y1 = a.y + hOf(a); x2 = b.x + W / 2; y2 = b.y; var my = Math.round((y1 + y2) / 2);
        seg(x1, y1, x1, my); seg(x1, my, x2, my); seg(x2, my, x2, y2); lx = Math.round((x1 + x2) / 2) - 60; ly = my - 12;
      } else {
        x1 = a.x + W; y1 = a.y + 24; x2 = b.x; y2 = b.y + 24; var mx = Math.round((x1 + x2) / 2);
        seg(x1, y1, mx, y1); seg(mx, y1, mx, y2); seg(mx, y2, x2, y2); lx = mx - 60; ly = Math.round((y1 + y2) / 2) - 12;
      }
      ports.push({ l: (x1 - 5) + 'px', t: (y1 - 5) + 'px', bd: col }); ports.push({ l: (x2 - 5) + 'px', t: (y2 - 5) + 'px', bd: col });
      if (p.label) { labels.push({ l: lx + 'px', t: ly + 'px', text: p.label, bd: p.tone === 'ok' ? '#bfe0cd' : (p.tone === 'loop' ? '#f0e1b8' : '#f0d5dc'), bg: p.tone === 'ok' ? '#f3f8f4' : (p.tone === 'loop' ? '#fdf8ea' : '#fdf4f6'), fg: p.tone === 'ok' ? '#177a53' : (p.tone === 'loop' ? '#7a5200' : '#a23a52') }); }
    });
    var s0 = def(selStep) || DEF.write;
    var gOfStep = groups.filter(function (g) { return g.steps.indexOf(selStep) >= 0; })[0] || groups[0];
    var isAI = !!s0.model;
    var exec = (st.exec || {})[selStep] || 'api';
    var how = (st.how || {})[selStep] || 'pull';
    var setFor = function (name, val) { return function () { var o = Object.assign({}, st[name] || {}); o[selStep] = val; var p = {}; p[name] = o; self.setState(p); }; };
    var rev = (st.rev || {})[selStep] || 'level';
    var REV = {
      level: 'It follows the level of the workflow. Nothing extra.',
      before: 'A person approves before this step runs, at every level.',
      after: 'The step runs, then a person looks at the result before the run goes on.',
      error: 'A person is asked only when this step fails after its retries.'
    };
    var EXEC = {
      api: { hint: 'A model called with the key of this site. It runs unattended and its cost counts against the budget.', fields: (s0.fields || []).filter(function (f) { return f.k !== 'Runs on'; }) },
      mine: { hint: 'Your own agent on your own machine does this step. The site key is not used.', fields: [{ k: 'Machine and agent', v: 'Lena’s MacBook · Claude Code', note: 'connected' }, { k: 'If the machine is off', v: 'Wait 2 h, then use the API model', note: 'fallback' }] },
      server: { hint: 'A coding agent started by the runner on the server, in a sandbox, with an API key.', fields: [{ k: 'Agent', v: 'Claude Code · server runner', note: 'sandbox: container' }, { k: 'Signs in with', v: 'The Anthropic key of this site', note: 'API' }] }
    };
    var HOW = {
      pull: 'The run parks here and the step shows up in your agent as a task. You start the agent; it claims the task, works and submits. It runs under your own login, because you are the one running it.',
      push: 'A small runner on your machine receives the step and starts the agent, with nobody there. It signs in with a key or a local model kept on that machine. Your subscription login stays off here until the vendor allows it.'
    };
    var seg3 = function (key, label, cur, fn) { var on = key === cur; return { label: label, bg: on ? '#ffffff' : 'transparent', fg: on ? '#17161a' : '#5c5a54', sh: on ? '0 1px 2px rgba(30,28,24,0.08)' : 'none', pick: fn }; };
    var dropOf = function (name, kind) { return function () { var r2 = Object.assign({}, removed); var k = selStep + ':' + kind; r2[k] = (r2[k] || []).concat([name]); self.setState({ removed: r2 }); }; };
    var selTools = toolsOf(selStep).map(function (name) {
      var cur = polOf(selStep, name); var r = RISK[TOOLS[name][1]];
      var o = function (key, label) { return seg3(key, label, cur, function () { var p2 = Object.assign({}, pol); p2[selStep + ':' + name] = key; self.setState({ pol: p2 }); }); };
      return { name: name, sub: TOOLS[name][0], risk: r[0], riskBg: r[1], riskFg: r[2], opts: [o('alone', 'Runs alone'), o('ask', 'Asks first'), o('never', 'Never')], drop: dropOf(name, 'tools') };
    });
    var selSkills = skillsOf(selStep).map(function (n) { return { name: n, sub: SKILLS[n], drop: dropOf(n, 'skills') }; });
    var tab = function (key, label, cur, field) { var on = key === cur; return { label: label, bg: on ? '#ffffff' : 'transparent', fg: on ? '#4f4bcc' : '#5c5a54', sh: on ? '0 1px 2px rgba(30,28,24,0.08)' : 'none', pick: function () { var o = {}; o[field] = key; self.setState(o); } }; };
    var chip = function (key, label) { var on = key === sub; return { label: label, bg: on ? '#f2f1fc' : '#ffffff', fg: on ? '#4f4bcc' : '#5c5a54', bd: on ? '#dcdbf5' : '#ecebe6', pick: function () { self.setState({ sub: key }); } }; };
    var g0 = byId[selGroup] || groups[0];
    var routes = PIPES.filter(function (p) { return p.from === g0.id; }).map(function (p) {
      return { when: p.back ? 'If changes are asked (loop)' : (p.label || 'Always'), to: byId[p.to] ? byId[p.to].name : '', bg: p.tone === 'ok' ? '#edf7f1' : (p.tone === 'no' ? '#fbeef1' : (p.tone === 'loop' ? '#fdf3dc' : '#f2f1ec')), fg: p.tone === 'ok' ? '#177a53' : (p.tone === 'no' ? '#a23a52' : (p.tone === 'loop' ? '#8a5a00' : '#5c5a54')),
        rule: p.back ? 'approve.answer == "changes" · goes back, at most 2 visits, then takes "If rejected"' : (p.tone === 'ok' ? 'approve.answer == "approved"' : (p.tone === 'no' ? 'approve.answer == "rejected" or the card expired' : 'no condition: every result goes on')) };
    });
    var T = function (name, icon, tone, kind, ai) { return { name: name, icon: icon, tone: tone, kind: kind, ai: !!ai }; };
    var libItem = function (t) {
      return { name: t.name, icon: P[t.icon], drag: function () { self.dragging = { type: t }; }, add: function () { self.dragging = { type: t }; dropInto(selGroup); } };
    };
    var LG = function (label, tone, items) { return { label: label, tile: TONE[tone][0], ink: TONE[tone][1], items: items.map(libItem) }; };
    var give = function (name, kind) {
      return { name: name, icon: kind === 'tools' ? P.plug : P.book, drag: function () { }, add: function () { if (!isAI) { return; } var a = Object.assign({}, added); var k = selStep + ':' + kind; var have = ((def(selStep) || {})[kind] || []).concat(a[k] || []); if (have.indexOf(name) < 0) { a[k] = (a[k] || []).concat([name]); } var r2 = Object.assign({}, removed); r2[k] = (r2[k] || []).filter(function (n) { return n !== name; }); self.setState({ added: a, removed: r2, rail: 'step', sub: kind }); } };
    };
    var libGroups = lib === 'steps' ? [
      LG('Triggers', 'trigger', [T('Schedule', 'cal', 'trigger', 'Trigger'), T('Webhook', 'link', 'trigger', 'Trigger'), T('CMS event', 'bolt', 'trigger', 'Trigger'), T('Chat message', 'chat', 'trigger', 'Trigger')]),
      LG('AI', 'ai', [T('Generate', 'spark', 'ai', 'AI step', true), T('Extract', 'list', 'ai', 'AI step', true), T('Classify', 'list', 'ai', 'AI step', true), T('Agent', 'spark', 'ai', 'AI agent', true), T('Coding agent', 'code', 'ai', 'Agent session', true), T('Compare models', 'spark', 'ai', 'AI step', true)]),
      LG('Logic', 'action', [T('Condition', 'branch', 'action', 'Logic'), T('Loop', 'loop', 'action', 'Logic'), T('Wait', 'clock', 'action', 'Logic'), T('For each', 'list', 'action', 'Logic'), T('Sub-workflow', 'link', 'action', 'Logic'), T('Fan out', 'branch', 'action', 'Logic'), T('Join', 'branch', 'action', 'Logic')]),
      LG('Actions', 'cms', [T('HTTP request', 'globe', 'action', 'Action'), T('CMS action', 'doc', 'cms', 'CMS action'), T('Lua script', 'code', 'action', 'Action'), T('Send a message', 'send', 'action', 'Action'), T('MCP tool', 'plug', 'action', 'Action'), T('Save a note', 'data', 'trigger', 'Action')]),
      LG('People and checks', 'human', [T('Approval', 'user', 'human', 'Decision'), T('Question', 'chat', 'human', 'Decision'), T('Fill a form', 'list', 'human', 'Decision'), T('Checks', 'check', 'checks', 'Checks')])
    ] : (lib === 'tools' ? [
      { label: 'CMS tools', tile: '#fbf0e3', ink: '#8a5a00', items: ['blog.read_posts', 'blog.read_tags', 'blog.create_post', 'media.upload'].map(function (n) { return give(n, 'tools'); }) },
      { label: 'Knowledge and web', tile: '#e9f6ef', ink: '#177a53', items: ['knowledge.search', 'web.fetch'].map(function (n) { return give(n, 'tools'); }) },
      { label: 'Plugins and MCP servers', tile: '#eef1fb', ink: '#3d55b8', items: ['telegram.send_message', 'slack.post_message', 'github.create_issue'].map(function (n) { return give(n, 'tools'); }) }
    ] : [
      { label: 'Skills of this site', tile: '#e9f6ef', ink: '#177a53', items: ['mishka-blog-style', 'humanizer', 'brand-voice'].map(function (n) { return give(n, 'skills'); }) },
      { label: 'From packages', tile: '#eeedfb', ink: '#4f4bcc', items: ['seo-meta', 'seo-outline', 'fact-check'].map(function (n) { return give(n, 'skills'); }) }
    ]);
    return {
      groups: viewGroups, segs: segs, ports: ports, labels: labels,
      mini: groups.map(function (g) { return { l: Math.round(g.x / 6.2) + 'px', t: Math.round(g.y / 12) + 'px', h: Math.max(6, Math.round(hOf(g) / 12)) + 'px', bg: g.id === selGroup ? '#8b87ea' : '#cfcdc6' }; }),
      move: function (e) { var m = self.moving; if (!m) { return; } setGroups(function (gs) { var g = gs.filter(function (x) { return x.id === m.id; })[0]; g.x = Math.max(8, Math.round(e.clientX - m.dx)); g.y = Math.max(8, Math.round(e.clientY - m.dy)); }); },
      release: function () { self.moving = null; },
      addGroup: function () { setGroups(function (gs) { gs.push({ id: 'g' + gs.length, name: 'New group', mode: 'order', x: 40, y: 1040, steps: [] }); }, { grp: 'g' + groups.length, rail: 'group' }); },
      tidy: function () { self.setState({ groups: null }); },
      toggleRun: function () { self.setState({ run: !showRun }); },
      runBg: showRun ? '#17161a' : '#ffffff', runFg: showRun ? '#ffffff' : '#3a382f', runBd: showRun ? '#17161a' : '#ecebe6',
      goPublish: function () { self.setState({ rail: 'publish' }); },
      goAssistant: function () { self.setState({ rail: 'assistant' }); },
      libTabs: [tab('steps', 'Steps', lib, 'lib'), tab('tools', 'Tools', lib, 'lib'), tab('skills', 'Skills', lib, 'lib')],
      libCols: lib === 'steps' ? 'repeat(2, minmax(0, 1fr))' : 'minmax(0, 1fr)',
      libHint: lib === 'steps' ? 'Drag a step into a group, or press it to add it to "' + g0.name + '".' : (isAI ? 'Press one to give it to "' + s0.name + '".' : 'Select an AI step first, then give it tools or skills.'),
      libGroups: libGroups,
      railTabs: [tab('step', 'Step', rail, 'rail'), tab('group', 'Group', rail, 'rail'), tab('assistant', 'Assistant', rail, 'rail'), tab('publish', 'Publish', rail, 'rail')],
      railIsStep: rail === 'step', railIsGroup: rail === 'group', railIsAssistant: rail === 'assistant', railIsPublish: rail === 'publish',
      subTabs: [chip('setup', isAI ? 'Prompt' : 'Setup'), chip('tools', 'Tools ' + selTools.length), chip('skills', 'Skills ' + selSkills.length), chip('checks', 'Checks'), chip('guard', 'Guard'), chip('runs', 'Logs')],
      subSetup: sub === 'setup', subTools: sub === 'tools', subSkills: sub === 'skills', subChecks: sub === 'checks', subGuard: sub === 'guard', subRuns: sub === 'runs', pickTools: lib === 'tools' && sub === 'tools' && isAI, pickSkills: lib === 'skills' && sub === 'skills' && isAI,
      openTools: function () { self.setState({ lib: 'tools', rail: 'step', sub: 'tools' }); }, openSkills: function () { self.setState({ lib: 'skills', rail: 'step', sub: 'skills' }); },
      sel: {
        name: s0.name, kind: s0.kind, group: gOfStep.name, icon: P[s0.icon], tile: TONE[s0.tone][0], ink: TONE[s0.tone][1], instr: s0.instr, isAI: isAI, instrLabel: isAI ? 'Prompt' : 'What it does', instrMeta: isAI ? 'prompt v7 · about 140 tokens' : '', prompt: s0.prompt || s0.instr, promptBd: isAI ? '#c3c1f0' : '#ecebe6',
        execs: [seg3('api', 'An API model', exec, setFor('exec', 'api')), seg3('mine', 'My own agent', exec, setFor('exec', 'mine')), seg3('server', 'Server agent', exec, setFor('exec', 'server'))], execHint: EXEC[exec].hint,
        isMine: isAI && exec === 'mine', hows: [seg3('pull', 'My agent pulls it', how, setFor('how', 'pull')), seg3('push', 'Send it to my machine', how, setFor('how', 'push'))], howHint: HOW[how],
        fields: isAI ? EXEC[exec].fields : s0.fields, uses: s0.uses, gives: s0.gives,
        tools: selTools, toolsHint: isAI ? 'What this step may call, and whether it asks a person first.' : 'This step is plain automation. It calls no tools.',
        skills: selSkills, skillsHint: isAI ? 'Reusable instructions the model loads when it needs them.' : 'Skills belong to AI steps. This step has none.',
        reads: s0.reads || 'Nothing', writes: s0.writes || 'Nothing',
        checks: isAI ? [{ name: 'Links resolve', sub: 'Every link in the draft answers' }, { name: 'Grammar and spelling', sub: 'With the site word list' }, { name: 'Rubric judge', sub: 'Claude Sonnet 5.5, because the judge model wrote this draft' }] : [{ name: 'Output matches its schema', sub: 'The fields later steps expect are there' }],
        guard: s0.guard, guardWhy: s0.why,
        reviews: [seg3('level', 'By the level', rev, setFor('rev', 'level')), seg3('before', 'Before', rev, setFor('rev', 'before')), seg3('after', 'After', rev, setFor('rev', 'after')), seg3('error', 'If it fails', rev, setFor('rev', 'error'))], reviewHint: REV[rev] + ' A step can be stricter than the level, never looser.',
        runs: isAI ? [
          { what: 'Draft saved, then one link fixed', meta: 'run_8f3k2q · today 14:15 · 2 attempts · $0.14', dot: '#e0a23a' },
          { what: 'Finished on the first attempt', meta: 'run_8f3h9c · today 11:02 · 1 attempt · $0.10', dot: '#1f9d6b' },
          { what: 'Stopped: the budget for this step was reached', meta: 'run_8f39xa · yesterday 16:40 · $0.40', dot: '#c8546d' },
          { what: 'Finished on the first attempt', meta: 'run_8f2w1k · 10 Nov · 1 attempt · $0.12', dot: '#1f9d6b' }
        ] : [
          { what: 'Finished', meta: 'run_8f3k2q · today 14:15 · 0.8 s', dot: '#1f9d6b' },
          { what: 'Finished', meta: 'run_8f3h9c · today 11:02 · 0.6 s', dot: '#1f9d6b' },
          { what: 'Finished after 1 retry', meta: 'run_8f39xa · yesterday 16:40 · 2.1 s', dot: '#e0a23a' }
        ],
        stats: isAI ? [{ k: 'Finished well', v: '96%' }, { k: 'Usual time', v: '2m 05s' }, { k: 'Cost a run', v: '$0.11' }] : [{ k: 'Finished well', v: '99.8%' }, { k: 'Usual time', v: '0.8 s' }, { k: 'Cost a run', v: '$0.00' }],
        limits: [{ k: 'Budget for this step', v: isAI ? '$0.40 a run' : 'No model cost' }, { k: 'Timeout', v: isAI ? '5 min' : '30 s' }, { k: 'Retries', v: '2, with backoff' }, { k: 'If it still fails', v: 'Ask a person' }]
      },
      grp: {
        name: g0.name, count: g0.steps.length,
        modes: [seg3('order', 'In order', g0.mode, function () { setGroups(function (gs) { gs.filter(function (x) { return x.id === g0.id; })[0].mode = 'order'; }); }), seg3('same', 'Together', g0.mode, function () { setGroups(function (gs) { gs.filter(function (x) { return x.id === g0.id; })[0].mode = 'same'; }); }), seg3('each', 'For each item', g0.mode, function () { setGroups(function (gs) { gs.filter(function (x) { return x.id === g0.id; })[0].mode = 'each'; }); })],
        routes: routes,
        rules: [{ k: 'Level for this group', v: 'Same as the workflow (2)' }, { k: 'Budget for the group', v: '$0.60 a run' }, { k: 'If a step fails', v: 'Retry the group once' }, { k: 'Then', v: 'Ask a person' }, { k: 'Runs on', v: 'The server' }]
      },
      versions: [
        { n: 'v7', what: 'Adds the fix loop after the checks', meta: 'Draft · edited 12 s ago by Lena Fischer', state: 'Draft', sBg: '#f2f1fc', sFg: '#4f4bcc', bd: '#c3c1f0', bg: '#faf9ff' },
        { n: 'v6', what: 'Sharing to the channel became optional', meta: 'Live since 4 Nov · 112 runs · 96% finished well', state: 'Live', sBg: '#edf7f1', sFg: '#177a53', bd: '#ecebe6', bg: '#ffffff' },
        { n: 'v5', what: 'Research and writing split into two steps', meta: '21 Oct to 4 Nov · 204 runs', state: 'Roll back', sBg: '#f2f1ec', sFg: '#3a382f', bd: '#ecebe6', bg: '#ffffff' },
        { n: 'v4', what: 'First version with an approval', meta: '2 Oct to 21 Oct · 88 runs', state: 'Roll back', sBg: '#f2f1ec', sFg: '#3a382f', bd: '#ecebe6', bg: '#ffffff' }
      ],
      publishChecks: [
        { name: 'Every step has what it needs', sub: 'Models, connections and inputs are set', dot: '#1f9d6b', bd: '#ecebe6', bg: '#ffffff' },
        { name: 'Every group has a way out', sub: 'No group ends without a pipe or an end', dot: '#1f9d6b', bd: '#ecebe6', bg: '#ffffff' },
        { name: 'Every loop has a cap', sub: 'Write: at most 2 rounds', dot: '#1f9d6b', bd: '#ecebe6', bg: '#ffffff' },
        { name: 'No outside action without a person', sub: 'Publish and share sit behind the approval', dot: '#1f9d6b', bd: '#ecebe6', bg: '#ffffff' },
        { name: 'The 20 saved test cases', sub: '19 pass. 1 scores lower than v6: open it first', dot: '#d99a1c', bd: '#f0e1b8', bg: '#fdf8ea' }
      ]
    };
  }
}
