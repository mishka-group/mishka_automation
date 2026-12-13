  // Coding agents and Settings: machines, factory tasks, connections, providers, plugins, limits, triggers, hooks, roles.
  // Everything is inside one function so its names cannot clash with the other data files.
  (function () {
    var TONE = { l: ['#eeedfb', '#4f4bcc'], g: ['#e9f6ef', '#177a53'], b: ['#eef1fb', '#3d55b8'], a: ['#fbf0e3', '#8a5a00'], r: ['#fbeef1', '#a23a52'], n: ['#f2f1ec', '#5c5a54'] };
    D.TONE6 = TONE;
    D.PILL5 = { ok: ['#edf7f1', '#177a53', G], warn: ['#fdf3dc', '#8a5a00', A], bad: ['#fbeef1', '#a23a52', R], info: ['#f2f1fc', '#4f4bcc', I], mute: ['#f2f1ec', '#5c5a54', '#a8a5a0'] };
    var slug = function (s) { return String(s).toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, ''); };

    // ---------- machines ----------
    D.machines = [
      { id: 'server', name: 'Server runner', kind: 'server', owner: '', icon: 'server', tone: 'g', agents: ['Claude Code', 'Codex', 'OpenCode'], signs: 'The API keys of the site', state: 'ok', stateText: 'Healthy', sub: 'Beside the CMS, as its own release', tags: ['Claude Code', 'Codex', 'OpenCode', 'API keys'], paired: 'installed 14 Oct', load: '3 sessions', seen: 'now', cap: 6,
        stats: [['Sessions now', '3', 'of 6 at once'], ['Tasks today', '18', '11 done, 6 open, 1 failed'], ['Cost on the site key', '$30.20', 'this month, all coding agents'], ['Last seen', 'now', 'heartbeat every 10 s']],
        facts: [['Runs as', 'Its own release, beside the CMS'], ['Agents', 'Claude Code, Codex, OpenCode'], ['Signs in with', 'The API keys of the site, never a personal login'], ['How steps reach it', 'Push: the engine sends a signed task'], ['Sandbox', 'A container for each run'], ['Version', 'runner 0.1.4']],
        rules: [['Call tools', 'Only through the hub', 'some'], ['Publish, merge, pay', 'Asks a person', 'ask'], ['Pass its own work', 'Never', 'no'], ['Run with nobody there', 'Yes, with API keys', 'ok']] },
      { id: 'lena', name: 'Lena’s MacBook', kind: 'mcp', owner: 'lena', icon: 'laptop', tone: 'l', agents: ['Claude Code'], signs: 'Her own login', state: 'ok', stateText: 'Connected', sub: 'MCP mode · she started the agent herself', tags: ['Claude Code', 'her login'], paired: 'paired 3 Nov', load: '1 task claimed', seen: 'now', cap: 1,
        stats: [['Steps set to run here', '6', 'in 3 workflows'], ['Tasks today', '4', '3 done, 1 claimed'], ['Cost on the site key', '$0.00', 'it runs on her own login'], ['Last seen', 'now', 'the agent is open']],
        facts: [['Owner', 'Lena Fischer'], ['Agent', 'Claude Code'], ['Signs in with', 'Her own login'], ['How steps reach it', 'Pull: the agent claims a task'], ['When it is off', 'Steps wait 2 h, then use the API model'], ['The runner', 'Not installed. Needed for unattended steps.']],
        rules: [['Call tools', 'Only through the hub', 'some'], ['Publish, merge, pay', 'Asks a person', 'ask'], ['Pass its own work', 'Never', 'no'], ['Run with nobody there', 'Needs the runner', 'n']] },
      { id: 'oscar', name: 'Oscar’s laptop', kind: 'mcp', owner: 'oscar', icon: 'laptop', tone: 'l', agents: ['Codex'], signs: 'His own login', state: 'idle', stateText: 'Idle', sub: 'MCP mode', tags: ['Codex', 'his login'], paired: 'paired 28 Oct', load: 'last seen 12:40', seen: '12:40', cap: 1,
        stats: [['Steps set to run here', '2', 'in 1 workflow'], ['Tasks today', '1', '1 claimed, not started'], ['Cost on the site key', '$0.00', 'it runs on his own login'], ['Last seen', '12:40', 'the agent is closed']],
        facts: [['Owner', 'Oscar Ribeiro'], ['Agent', 'Codex'], ['Signs in with', 'His own login'], ['How steps reach it', 'Pull: the agent claims a task'], ['When it is off', 'Steps wait 2 h, then use the API model'], ['The runner', 'Not installed. Needed for unattended steps.']],
        rules: [['Call tools', 'Only through the hub', 'some'], ['Publish, merge, pay', 'Asks a person', 'ask'], ['Pass its own work', 'Never', 'no'], ['Run with nobody there', 'Needs the runner', 'n']] },
      { id: 'build', name: 'Build machine', kind: 'runner', owner: '', icon: 'plug', tone: 'n', agents: [], signs: '', state: 'off', stateText: 'Pair it', sub: 'A runner on your own hardware: it calls out, tasks are signed', tags: ['Not paired yet'], paired: '', load: 'outbound only', seen: 'never', cap: 0,
        stats: [['Steps set to run here', '0', 'nothing can use it yet'], ['Tasks today', '0', 'it is not paired'], ['Cost on the site key', '$0.00', 'a runner uses its own key'], ['Last seen', 'never', 'waiting for its first call']],
        facts: [['Owner', 'Nobody yet'], ['Agent', 'Chosen when it is paired'], ['Signs in with', 'A key or a local model on that machine'], ['How steps reach it', 'Push: the runner calls out and takes signed tasks'], ['When it is off', 'Steps wait, then use the API model if you allowed that'], ['The runner', 'Not installed']],
        rules: [['Call tools', 'Only through the hub', 'some'], ['Publish, merge, pay', 'Asks a person', 'ask'], ['Pass its own work', 'Never', 'no'], ['Run with nobody there', 'Yes, once paired', 'ok']] }
    ];
    D.machineList = function (S) {
      var gone = S.unpaired || {}; var names = S.mnames || {};
      var made = (S.paired || []).map(function (m) { var own = m.owner ? D.person(m.owner).name : 'Nobody yet';
        return { id: m.id, name: m.name, kind: m.kind, owner: m.owner, icon: m.kind === 'runner' ? 'plug' : 'laptop', tone: 'l', agents: [m.agent], signs: m.kind === 'runner' ? 'A key on that machine' : 'Their own login', state: 'new', stateText: 'Waiting for its first call', sub: (m.kind === 'runner' ? 'A runner: nobody has to be there' : 'MCP mode') + ' · paired just now', tags: [m.agent, m.kind === 'runner' ? 'unattended' : 'their login'], paired: 'paired just now', load: 'code ends in 10 min', seen: 'never', cap: 1, isNew: true,
          stats: [['Steps set to run here', '0', 'set it on a step in the builder'], ['Tasks today', '0', 'it has not called yet'], ['Cost on the site key', '$0.00', 'it uses its own login or key'], ['Last seen', 'never', 'the pairing code ends in 10 min']],
          facts: [['Owner', own], ['Agent', m.agent], ['Signs in with', m.kind === 'runner' ? 'A key or a local model on that machine' : 'Their own login'], ['How steps reach it', m.kind === 'runner' ? 'Push: the runner takes signed tasks' : 'Pull: the agent claims a task'], ['When it is off', 'Steps wait ' + (m.wait || '2') + ' h, then ' + (m.fallback === false ? 'stop' : 'use the API model')], ['The runner', m.kind === 'runner' ? 'Installed with the pairing' : 'Not installed. Needed for unattended steps.']],
          rules: [['Call tools', 'Only through the hub', 'some'], ['Publish, merge, pay', 'Asks a person', 'ask'], ['Pass its own work', 'Never', 'no'], ['Run with nobody there', m.kind === 'runner' ? 'Yes' : 'Needs the runner', m.kind === 'runner' ? 'ok' : 'n']] }; });
      var paused = S.mpause || {};
      return D.machines.concat(made).filter(function (m) { return !gone[m.id]; }).map(function (m) { if (!names[m.id] && !paused[m.id]) { return m; } var o = {}; Object.keys(m).forEach(function (k) { o[k] = m[k]; });
        if (names[m.id]) { o.name = names[m.id]; }
        if (paused[m.id] && m.state !== 'off') { o.state = 'paused'; o.stateText = 'Paused'; o.load = 'takes no new task'; }
        return o; });
    };
    D.machine = function (id, S) {
      var all = D.machineList(S || {}); var hit = all.filter(function (m) { return m.id === id || slug(m.name) === slug(id); })[0];
      if (hit) { return hit; }
      var known = D.machines.filter(function (m) { return m.id === id; })[0];
      if (known) { var o = {}; Object.keys(known).forEach(function (k) { o[k] = known[k]; }); o.state = 'gone'; o.stateText = 'Unpaired'; return o; }
      var per = D.people.filter(function (x) { return x.id === id; })[0];
      return { id: String(id), name: per ? per.name.split(' ')[0] + '’s laptop' : String(id), kind: 'mcp', owner: per ? per.id : '', icon: 'laptop', tone: 'n', agents: ['Claude Code'], signs: 'Their own login', state: 'idle', stateText: 'Idle', sub: 'MCP mode', tags: ['Claude Code'], paired: 'paired this month', load: 'not seen today', seen: 'yesterday', cap: 1, generic: true,
        stats: [['Steps set to run here', '0', 'in no workflow'], ['Tasks today', '0', 'nothing claimed'], ['Cost on the site key', '$0.00', 'it uses its own login'], ['Last seen', 'yesterday', 'the agent is closed']],
        facts: [['Owner', per ? per.name : 'Not set'], ['Agent', 'Claude Code'], ['Signs in with', 'Their own login'], ['How steps reach it', 'Pull: the agent claims a task'], ['When it is off', 'Steps wait 2 h, then use the API model'], ['The runner', 'Not installed. Needed for unattended steps.']],
        rules: [['Call tools', 'Only through the hub', 'some'], ['Publish, merge, pay', 'Asks a person', 'ask'], ['Pass its own work', 'Never', 'no'], ['Run with nobody there', 'Needs the runner', 'n']] };
    };
    D.AF = {};
    D.AF.pair = function (H) {
      var S = H.S;
      return { title: 'Pair a machine', sub: 'The machine calls this site, never the other way. It ends with a code that works once.', icon: 'laptop', w: 760, submit: 'Make the pairing code', busy: 'Making the code…',
      note: 'The code ends in 10 minutes. Nothing runs on the machine until its agent or runner has used it.', tabs: ['The machine', 'Limits'],
      fields: [
        { tab: 0, k: 'name', label: 'Name', kind: 'text', req: true, len: 40, ph: 'Build machine', help: 'Shown on steps, tasks and in the activity log.' },
        { tab: 0, k: 'owner', label: 'Whose machine is it', kind: 'select', val: 'alex', opts: [['', 'Nobody: a shared machine']].concat(D.people.filter(function (p) { return p.maker; }).map(function (p) { return [p.id, p.name]; })), help: 'The owner may unpair it and sees its tasks first.' },
        { tab: 0, k: 'mode', label: 'How does work reach it?', kind: 'cards', cols: 2, val: 'mcp', opts: [['mcp', 'Its agent pulls the work', 'MCP mode. A person starts the agent with their own login, and the agent claims a task.'], ['runner', 'A runner takes signed tasks', 'Nobody has to be there. The runner calls out, takes a signed task and starts the agent with a key on that machine.']] },
        { tab: 0, k: 'agent', label: 'Which agent', kind: 'select', span: 2, val: 'Claude Code', opts: ['Claude Code', 'Codex', 'OpenCode'] },
        { tab: 0, k: 'i1', kind: 'info', when: { k: 'mode', is: 'mcp' }, text: 'A subscription login is used only this way: by a person who starts the agent. Runs that start by themselves use API keys.' },
        { tab: 0, k: 'i2', kind: 'info', tone: 'warn', when: { k: 'mode', is: 'runner' }, text: 'The runner needs a key or a local model on that machine. Its secrets stay there and never reach this site.' },
        { tab: 1, k: 'atOnce', label: 'Tasks at once', kind: 'num', unit: 'tasks', req: true, val: 1, min: 1, max: 8 },
        { tab: 1, k: 'hours', label: 'When it may work', kind: 'select', val: 'any', opts: [['any', 'Any time'], ['day', 'Working hours, 08:00 to 18:00'], ['night', 'Nights only, 20:00 to 06:00']] },
        { tab: 1, k: 'wait', label: 'When it is off, a step waits', kind: 'num', unit: 'hours', val: 2, min: 0, max: 72, help: '0 means it does not wait at all.' },
        { tab: 1, k: 'fallback', label: 'Then use the API model', kind: 'toggle', val: true, note: 'When it is off, the step stops after the wait and tells its owner.' },
        { tab: 1, k: 'projects', label: 'Which projects may send it work', kind: 'multi', req: true, reqText: 'Pick at least one project.', val: ['Engineering'], opts: D.projects.map(function (p) { return p[0]; }) }
      ],
      done: function (v) {
        var list = (S.paired || []).slice(); var id = 'm' + (list.length + 1); var code = ['7K2-94Q', '3HX-51M', '9PD-20R'][list.length % 3];
        list.push({ id: id, name: v.name, kind: v.mode, agent: v.agent, owner: v.owner, wait: v.wait, fallback: v.fallback });
        H.put({ paired: list });
        var cmd = v.mode === 'runner' ? 'mishka-runner pair --site https://mishka.tools --code ' + code : 'claude mcp add --transport http mishka https://mishka.tools/mcp/dev\n# then tell the agent: pair with code ' + code;
        H.drawer({ title: 'Pair "' + v.name + '"', sub: 'Run this on the machine. The code works once and ends in 10 minutes.', icon: 'laptop', tone: 'info', chips: [['Code ' + code, 'info'], ['ends in 10 min', 'warn']],
          sections: [{ t: 'On the machine', code: cmd, codeTitle: v.mode === 'runner' ? 'Install the runner first, then:' : 'In a terminal:' },
            { t: 'What happens next', list: [{ t: 'The machine calls this site with the code', n: 'Only outbound. Nothing has to be opened on its network.', tone: 'info' }, { t: 'It gets its own key, sealed', n: 'The code is thrown away. The key can be revoked here at any time.', tone: 'info' }, { t: 'It shows as "Connected"', n: 'Then you can pick it on a step: "Who does the work".', tone: 'ok' }] },
            { note: 'Until then it shows as "Waiting for its first call". A code that was not used in time makes no machine.', tone: 'mute' }],
          actions: [{ label: 'Copy the command', keep: true, do: function () { H.toast('Copied.', { tone: 'info', ms: 1800 }); } }, { label: 'Open the machine', kind: 'primary', file: 'Machine', sel: { machine: id } }] })();
        H.toast('"' + v.name + '" is waiting for its first call.');
      } };
    };
    D.machineSteps = function (m) {
      var rows = { lena: [['publish-post', 'Draft the post'], ['publish-post', 'Pick tags and an image'], ['share-post', 'Write the teaser'], ['share-post', 'Check the tone'], ['translate-docs', 'Translate it'], ['translate-docs', 'Check the terms']],
        oscar: [['changelog-writer', 'Group them'], ['changelog-writer', 'Write the entry']],
        server: [['fix-an-issue', 'Write the fix'], ['fix-an-issue', 'Find the code'], ['changelog-writer', 'Commit the changelog'], ['nightly-cve', 'Open issues']] }[m.id] || [];
      return rows.map(function (r) { var w = D.wf(r[0]); return { wf: r[0], wfName: w.name, step: r[1], project: w.project, fall: m.kind === 'server' ? 'Runs on the API keys of the site' : 'Waits 2 h, then the API model' }; });
    };
    D.machineTasks = function (m, S, sim) {
      if (m.id === 'lena') { return [
        { t: 'Write the draft', from: 'Publish a post from a URL · run 48,214', kind: 'step', when: '14:15', res: 'Passed', tone: 'ok', file: 'Run', sel: { wf: 'publish-post', run: '48214', runState: 'wait' } },
        { t: 'Tag page shows its empty state twice', from: 'mishka_blog · 215', kind: 'task', when: '13:20', res: 'Claimed', tone: 'info', file: 'Task', sel: { task: 't215' } },
        { t: 'Translate the release notes', from: 'Docs translator handed it over', kind: 'step', when: '11:40', res: 'Passed', tone: 'ok', file: 'Run', sel: { wf: 'translate-docs', run: '48102', runState: 'ok' } },
        { t: 'Outline: installer hooks', from: 'Publish a post from a URL · run 48,188', kind: 'step', when: '11:02', res: 'Sent back once', tone: 'warn', file: 'Run', sel: { wf: 'publish-post', run: '48188', runState: 'asked' } }]; }
      var rows = D.taskList(S).filter(function (t) { return t.machine === m.id; }).map(function (t) { var L = D.taskLive(t, sim, S); var st = D.TASKST[L.state];
        return { t: t.title, from: t.repo + ' · ' + t.no, kind: 'task', when: t.started, res: st[0].split(':')[0], tone: st[1], file: 'Task', sel: { task: t.id }, moving: L.moving, st: L.state }; });
      if (m.id === 'server') { rows = rows.concat([
        { t: 'Commit the changelog', from: 'Changelog writer · run 48,144', kind: 'step', when: '06:02', res: 'Passed', tone: 'ok', file: 'Run', sel: { wf: 'changelog-writer', run: '48144', runState: 'ok' }, st: 'done' },
        { t: 'Open issues', from: 'Nightly CVE watch · run 48,101', kind: 'step', when: '02:00', res: 'Passed', tone: 'ok', file: 'Run', sel: { wf: 'nightly-cve', run: '48101', runState: 'ok' }, st: 'done' }]); }
      return rows;
    };
    D.machineLog = function (m, T) {
      var base = { lena: [['14:15', 'tasks.claim · Write the draft', 'claimed', 'ok'], ['14:15', 'tasks.context · prompt, inputs, 3 tools', 'read', 'ok'], ['14:17', 'blog.create_post, through the hub', 'ok', 'ok'], ['14:17', 'tasks.submit · draft 4183', 'server checks ran', 'ok'], ['13:20', 'tasks.claim · mishka_blog 215', 'claimed', 'ok'], ['11:02', 'tasks.submit · outline', 'sent back once', 'warn'], ['09:12', 'blog.publish_post, through the hub', 'refused: asks a person', 'bad']],
        oscar: [['12:40', 'the agent was closed', 'idle', 'mute'], ['12:31', 'tasks.claim · mishka_installer 88', 'claimed', 'ok'], ['12:30', 'tasks.list', '3 tasks', 'ok']],
        server: [['14:21', 'session 3 · mishka_cms_builder 96 · reads the code', 'working', 'ok'], ['14:19', 'session 2 · mishka_chelekom 507 · edits a template', 'working', 'ok'], ['14:12', 'session 1 · mishka_blog 212 · runs the tests', 'working', 'ok'], ['13:58', 'github.merge_pull_request, through the hub', 'refused: never', 'bad'], ['13:12', 'session · mishka_chelekom 512 · submitted', 'server checks ran', 'ok'], ['10:44', 'session · guarded_struct 44 · fix round 2 of 2', 'stopped, handed to a person', 'warn']] }[m.id] || [];
      if (m.state !== 'ok') { return base; }
      var live = m.id === 'server' ? [['session 1 · tasks.progress', 'working'], ['session 2 · repo.search, through the hub', 'ok · 140 ms'], ['session 3 · tests.run in the box', 'ok'], ['heartbeat', 'ok']] : [['tasks.progress · still reading', 'ok'], ['heartbeat', 'ok']];
      var n = Math.min(4, Math.floor(T / 11)); var out = [];
      for (var i = 0; i < n; i++) { var l = live[(Math.floor(T / 11) - i) % live.length]; out.push(['now', l[0], l[1], 'ok', true]); }
      return out.concat(base);
    };
    D.MACHST = { ok: ['#edf7f1', '#177a53', G], idle: ['#f2f1ec', '#5c5a54', '#a8a5a0'], off: ['#f2f1fc', '#4f4bcc', '#8b87ea'], 'new': ['#fdf3dc', '#8a5a00', A], gone: ['#fbeef1', '#a23a52', R], paused: ['#f2f1ec', '#5c5a54', '#a8a5a0'] };

    // ---------- factory tasks ----------
    D.AGENT = { cc: ['Claude Code', 'spark', '#eeedfb', '#4f4bcc'], cx: ['Codex', 'code', '#eef1fb', '#3d55b8'], oc: ['OpenCode', 'bolt', '#fbf0e3', '#8a5a00'], no: ['Nobody yet', 'dots', '#f2f1ec', '#6f6d68'] };
    D.STAGES = [['Reproduce', 'a failing test first'], ['Smallest fix', 'on its own branch'], ['Server checks', 'format, compile, tests'], ['Evidence', 'before and after'], ['Review', 'another model'], ['Pull request', 'a person says yes']];
    D.TASKST = { ready: ['Ready', 'mute'], claimed: ['Claimed', 'info'], planning: ['Planning: it reproduces the bug', 'info'], writing: ['Writing the fix', 'info'], checking: ['Checking on the server', 'warn'], waiting: ['Waits for approval', 'warn'], opening: ['Opening the pull request', 'info'], done: ['Done', 'ok'], failed: ['Failed: a person takes over', 'bad'], stopped: ['Stopped', 'mute'] };
    D.CHECKS5 = ['Format', 'Compile, warnings as errors', 'Tests', 'Credo', 'Dialyzer'];
    var task = function (id, no, repo, title, agent, machine, by, state, stage, o) {
      var t = { id: id, no: no, repo: repo, title: title, agent: agent, machine: machine, by: by, state: state, stage: stage, level: 1, source: 'issue ' + no, branch: 'auto/run-' + (4000 + (parseInt(no, 10) || 7) % 900) + '-' + slug(title).split('-').slice(0, 2).join('-'), wf: 'fix-an-issue', run: 48000 + (parseInt(no, 10) || 7) % 400, started: '13:20', turns: 4, cost: '$0.41', fixRound: 0, files: [], asks: null, mine: false };
      Object.keys(o || {}).forEach(function (k) { t[k] = o[k]; });
      return t;
    };
    D.tasks = [
      task('t341', '341', 'mishka_cms_core', 'Sitemap misses pages of the second site', 'no', '', 'alex', 'ready', 0, { started: 'not started', turns: 0, cost: '$0.00', mine: true, body: 'The sitemap of shop.mishka.tools lists only the pages of the first site. Each site should list its own pages.' }),
      task('t339', 'CVE watch', 'mishka_gervaz', 'Bump phoenix_live_view to 1.2.14', 'no', '', '', 'ready', 0, { source: 'CVE watch, 02:00', started: 'not started', turns: 0, cost: '$0.00', body: 'An advisory matches the lock file. The fix is a version bump and a test run.' }),
      task('t336', '336', 'mishka_document', 'Search results ignore the site language', 'no', '', 'mina', 'ready', 0, { started: 'not started', turns: 0, cost: '$0.00', body: 'A search on the German docs returns English pages first.' }),
      task('t334', '219', 'mishka_blog', 'The RSS feed has no language tag', 'no', '', 'lena', 'ready', 0, { started: 'not started', turns: 0, cost: '$0.00', body: 'Feed readers cannot tell the language of a post.' }),
      task('t215', '215', 'mishka_blog', 'Tag page shows its empty state twice', 'cc', 'lena', 'lena', 'claimed', 0, { started: '13:20', turns: 1, cost: '$0.00', body: 'On a tag with no posts the "Nothing here yet" block renders two times.' }),
      task('t88', '88', 'mishka_installer', 'Docs: hook priorities', 'cx', 'oscar', 'oscar', 'claimed', 0, { started: '12:31', turns: 0, cost: '$0.00', body: 'The guide does not say that a lower number runs first.' }),
      task('t212', '212', 'mishka_blog', 'Feed shows drafts to signed-out readers', 'cc', 'server', 'alex', 'writing', 1, { started: '13:58', turns: 6, cost: '$0.92', mine: true, branch: 'auto/run-4190-feed-drafts', run: 48212, live: 'hero', body: 'GET /blog/feed as a guest returns posts that are still drafts.',
        files: [['lib/mishka_blog/feed.ex', 9, 2], ['test/mishka_blog/feed_test.exs', 5, 1]],
        asks: { text: 'Push the branch and open a draft pull request?', who: ['alex'], card: '', note: 'A permission request from the agent becomes a decision. This approval covers this one call, on this branch.' } }),
      task('t507', '507', 'mishka_chelekom', 'Combobox loses focus in Safari', 'oc', 'server', 'ben', 'writing', 1, { started: '14:06', turns: 3, cost: '$0.38', live: 'write', body: 'After picking an option with the keyboard, focus jumps to the page.', files: [['priv/components/combobox.eex', 6, 3]] }),
      task('t96', '96', 'mishka_cms_builder', 'Undo skips a moved block', 'cc', 'server', 'oscar', 'planning', 0, { started: '14:11', turns: 2, cost: '$0.17', live: 'plan', body: 'Undo after a drag restores the block before the moved one.' }),
      task('t61', '61', 'mishka_document', 'Search ignores the version filter', 'cc', 'server', 'mina', 'checking', 2, { started: '13:31', turns: 8, cost: '$0.74', live: 'check', body: 'Choosing version 0.0.4 still lists pages of 0.0.5.', files: [['lib/mishka_document/search.ex', 11, 4], ['test/mishka_document/search_test.exs', 9, 0]] }),
      task('t512', '512', 'mishka_chelekom', 'Modal traps focus after it closes', 'oc', 'server', 'ben', 'checking', 2, { started: '13:12', turns: 11, cost: '$1.04', fixRound: 1, body: 'After Escape the next Tab goes into the closed modal.', files: [['priv/components/modal.eex', 8, 5], ['test/modal_test.exs', 6, 0]], failedCheck: 'Tests: 1 of 96 failed. Fix round 1 of 2 is running.' }),
      task('t338', '338', 'mishka_cms_core', 'Review: redirect cache key', 'cc', 'server', 'oscar', 'waiting', 5, { started: '11:48', turns: 9, cost: '$0.92', run: 48171, body: 'Two redirects that differ only in the query share one cache entry.', files: [['lib/mishka_cms_core/redirects/cache.ex', 7, 3], ['test/mishka_cms_core/redirects_test.exs', 12, 0]],
        asks: { text: 'Let the coding agent open a pull request', who: ['oscar', 'lena'], card: 'c2', note: 'It opens a pull request on mishka-group/mishka_cms_core. Level 1 asks every time. The card is in Decisions too.' } }),
      task('t44', '44', 'guarded_struct', 'Error path for nested lists', 'cx', 'server', 'oscar', 'failed', 2, { started: '10:02', turns: 17, cost: '$1.63', fixRound: 2, body: 'An error inside a list of sub fields reports the wrong index.', files: [['lib/guarded_struct/derive/validation.ex', 21, 9]], failedCheck: 'Tests: 2 of 318 still fail after fix round 2 of 2. It stopped and handed the task to a person.' }),
      task('t130', '130', 'mishka_gervaz', 'Table export keeps its filters', 'cc', 'server', 'lena', 'done', 6, { started: '09:10', turns: 7, cost: '$0.58', merged: 'Merged by Lena Fischer at 10:22', files: [['lib/mishka_gervaz/table/export.ex', 14, 6]] }),
      task('t85', '85', 'mishka_installer', 'Hook test no longer flaky', 'cx', 'server', 'oscar', 'done', 6, { started: '08:40', turns: 5, cost: '$0.44', merged: 'Merged by Oscar Ribeiro at 09:31', files: [['test/mishka_installer/hook_test.exs', 18, 11]] })
    ];
    var DONE_MORE = [['mishka_blog', '209', 'Post list keeps its page after a delete'], ['mishka_cms_core', '331', 'Media: wrong size label over 1 GB'], ['mishka_chelekom', '498', 'Tabs: arrow keys skip a disabled tab'], ['mishka_document', '57', 'Version badge wraps on phones'], ['mishka_gervaz', '127', 'Form keeps a stale error after a fix'], ['mishka_installer', '81', 'Event list sorts by name'], ['mishka_blog', '205', 'Draft badge on the cards view']];
    DONE_MORE.forEach(function (d, i) { D.tasks.push(task('td' + i, d[1], d[0], d[2], i % 2 ? 'cx' : 'cc', 'server', i % 2 ? 'oscar' : 'lena', 'done', 6, { started: ['08:22', '08:05', '07:48', '07:31', '07:12', '06:55', '06:40'][i], turns: 4 + i, cost: '$0.' + (31 + i * 7), merged: 'Merged by ' + (i % 2 ? 'Oscar Ribeiro' : 'Lena Fischer'), extra: true })); });
    D.taskList = function (S) {
      var claims = S.claims || {};
      var withClaim = function (t) { var c = claims[t.id]; if (!c) { return t; } var o = {}; Object.keys(t).forEach(function (k) { o[k] = t[k]; });
        if (c === 'free') { o.agent = 'no'; o.machine = ''; o.state = 'ready'; o.started = 'not started'; o.live = ''; return o; }
        o.agent = c.agent; o.machine = c.machine; o.state = 'claimed'; o.started = 'just now'; o.claimedNow = true; return o; };
      return (S.newTasks || []).map(function (m) { return task(m.id, m.no, m.repo, m.title, m.agent, m.machine, 'alex', m.agent === 'no' ? 'ready' : 'claimed', 0, { started: 'just now', turns: 0, cost: '$0.00', mine: true, isNew: true, level: m.level, source: m.source, body: m.body || 'Created by hand just now.' }); }).concat(D.tasks).map(withClaim);
    };
    D.task = function (id, S) {
      var hit = D.taskList(S || {}).filter(function (t) { return t.id === id || t.no === String(id); })[0];
      if (hit) { return hit; }
      return task(String(id), String(id).replace(/^t/, ''), 'mishka_cms_core', 'Task ' + String(id).replace(/^t/, ''), 'cc', 'server', 'oscar', 'writing', 1, { live: 'write', generic: true, body: 'A coding task of this site.', files: [['lib/example.ex', 4, 1]] });
    };
    // What a task looks like right now. Tasks with `live` move with the shared clock.
    D.taskLive = function (t, sim, S) {
      var T = sim.T; var o = { state: t.state, stage: t.stage, prog: 0, moving: false, turn: t.turns, checks: 0, fixRound: t.fixRound, asks: false, note: '', since: 0 };
      var ans = (S.tasks || {})[t.id];
      if (!ans) { var tc = D.cards.filter(function (c) { return c.task === t.id && c.who.indexOf('alex') >= 0; })[0]; var tca = tc && (S.answered || {})[tc.id]; if (tca) { ans = { how: tca.how === 'approve' ? 'approve' : 'refuse', at: tca.at, why: tca.note || '' }; } }
      if (t.live === 'hero') {
        if (T < 18) { o.state = 'writing'; o.stage = 1; o.prog = T / 18; o.turn = T < 9 ? 6 : 7; o.moving = true; o.note = 'Turn ' + o.turn + ': it edits two files'; }
        else if (T < 48) { o.state = 'checking'; o.stage = 2; o.checks = Math.floor((T - 18) / 6); o.prog = ((T - 18) % 6) / 6; o.turn = 7; o.moving = true; o.note = 'Server checks: ' + o.checks + ' of 5 passed'; }
        else if (T < 58) { o.state = 'checking'; o.stage = 3; o.checks = 5; o.prog = (T - 48) / 10; o.turn = 7; o.moving = true; o.note = 'Evidence: it records before and after'; }
        else if (T < 68) { o.state = 'checking'; o.stage = 4; o.checks = 5; o.prog = (T - 58) / 10; o.turn = 7; o.moving = true; o.note = 'Review: another model reads the change'; }
        else { o.state = 'waiting'; o.stage = 5; o.checks = 5; o.turn = 7; o.asks = true; o.note = 'It asks: push the branch and open a draft pull request?'; o.since = T - 68; }
      }
      if (t.live === 'write') { var c = T % 36; o.state = 'writing'; o.stage = 1; o.prog = c / 36; o.turn = t.turns + Math.floor(T / 36) % 4; o.moving = true; o.note = 'Turn ' + o.turn + ': ' + ['it reads the component', 'it edits the template', 'it runs the tests of this file', 'it edits the template again'][Math.floor(c / 9)]; }
      if (t.live === 'plan') { var p = T % 30; o.state = 'planning'; o.stage = 0; o.prog = p / 30; o.turn = t.turns + Math.floor(T / 30) % 3; o.moving = true; o.note = ['It reads the issue and the code', 'It writes a test that fails', 'It runs the failing test'][Math.floor(p / 10)]; }
      if (t.live === 'check') { o.state = 'checking'; o.checks = Math.min(5, 3 + Math.floor(T / 25)); o.stage = T < 50 ? 2 : (T < 75 ? 3 : 4); o.prog = T < 50 ? (T % 25) / 25 : (T < 75 ? (T - 50) / 25 : (T % 20) / 20); o.moving = true; o.note = T < 50 ? 'Server checks: ' + o.checks + ' of 5 passed' : (T < 75 ? 'Evidence: it records before and after' : 'Review: another model reads the change'); }
      if (t.state === 'claimed') { o.note = t.machine === 'oscar' ? 'Claimed at ' + t.started + '. Not started: the machine is idle.' : 'Claimed at ' + t.started + '. The agent reads the issue.'; o.moving = t.machine !== 'oscar'; }
      if (t.state === 'checking' && !t.live) { o.checks = 2; o.moving = true; o.prog = (T % 14) / 14; o.note = t.failedCheck || 'Server checks are running'; }
      if (t.state === 'failed') { o.checks = 2; o.note = t.failedCheck; }
      if (t.state === 'done') { o.checks = 5; o.stage = 6; o.note = t.merged || 'The pull request was opened'; }
      if (t.state === 'ready') { o.note = 'Nobody took it yet'; }
      if (t.asks && t.asks.card) { var ca = sim.answered[t.asks.card];
        if (ca) { var d = T - ca.at; if (ca.how === 'approve') { if (d < 6) { o.state = 'opening'; o.stage = 5; o.prog = d / 6; o.moving = true; o.note = 'Approved. It pushes the branch and opens the pull request'; } else { o.state = 'done'; o.stage = 6; o.checks = 5; o.note = 'The pull request is open: ' + t.repo + '#' + (parseInt(t.no, 10) + 19); } } else { o.state = 'stopped'; o.note = 'A person said no. The branch is kept and nothing was pushed.'; } }
        else { o.asks = true; o.checks = 5; o.note = 'It asks: ' + t.asks.text.charAt(0).toLowerCase() + t.asks.text.slice(1); } }
      if (ans) { var dd = T - ans.at;
        if (ans.how === 'approve') { if (dd < 6) { o.state = 'opening'; o.stage = 5; o.prog = dd / 6; o.moving = true; o.asks = false; o.note = 'Approved. It pushes the branch and opens the pull request'; } else { o.state = 'done'; o.stage = 6; o.checks = 5; o.asks = false; o.moving = false; o.note = 'The draft pull request is open: ' + t.repo + '#' + (parseInt(t.no, 10) + 19); } }
        else if (ans.how === 'refuse') { o.state = 'stopped'; o.asks = false; o.moving = false; o.note = 'You refused: ' + (ans.why || 'no reason given') + '. The branch is kept and nothing was pushed.'; }
        else if (ans.how === 'stop') { o.state = 'stopped'; o.asks = false; o.moving = false; o.note = 'Stopped by you: ' + (ans.why || 'no reason given') + '. The branch is kept.'; }
        else if (ans.how === 'take') { o.state = 'stopped'; o.asks = false; o.moving = false; o.note = 'A person took it over. The branch is kept for them.'; } }
      return o;
    };
    D.taskCol = function (state) { return { ready: 0, claimed: 1, planning: 2, writing: 2, checking: 3, waiting: 4, failed: 4, opening: 2, done: 5, stopped: 5 }[state]; };
    D.taskThread = function (t, L) {
      var W = '#c9c7d1', GR = '#4fd39f', AM = '#f0b453', RO = '#f08aa0', DIM = '#8a877f';
      if (t.id === 't212') {
        var all = [
          ['turn 5', 'read lib/mishka_blog/feed.ex', W, 0], ['turn 5', 'ran mix test test/mishka_blog/feed_test.exs · 1 failure, as planned: the bug is reproduced', AM, 0],
          ['turn 6', 'edited lib/mishka_blog/feed.ex (+9 −2)', W, 3], ['turn 6', 'edited test/mishka_blog/feed_test.exs (+5 −1)', W, 6],
          ['14:09', 'the harness stopped · resumed from the provider session id, nothing lost', DIM, 9], ['turn 7', 'ran mix test · 212 passed', GR, 14],
          ['server', 'format passed', GR, 24], ['server', 'compile passed, no warnings', GR, 30], ['server', 'tests passed: 212 of 212', GR, 36], ['server', 'Credo passed', GR, 42], ['server', 'Dialyzer passed', GR, 48],
          ['proof', 'before: GET /blog/feed as a guest returned 3 drafts · after: 0 drafts', GR, 56], ['review', 'a reviewer on another model found nothing to change', GR, 66],
          ['turn 7', 'asks: push the branch and open a draft pull request', AM, 68]];
        return all.filter(function (l) { return L.sim.T >= l[3]; }).map(function (l) { return { t: l[0], m: l[1], fg: l[2] }; });
      }
      var out = [{ t: 'turn 1', m: 'read the issue: ' + t.title.toLowerCase(), fg: W }];
      if (L.state === 'ready') { return [{ t: 'ready', m: 'no agent took this task yet', fg: DIM }]; }
      if (L.state === 'claimed') { out.push({ t: t.started, m: 'claimed by ' + D.AGENT[t.agent][0] + ' on ' + D.machine(t.machine, {}).name, fg: AM }); return out; }
      out.push({ t: 'turn 1', m: 'searched the repository for the code it touches', fg: W });
      out.push({ t: 'turn 2', m: 'wrote a test that fails: the bug is reproduced', fg: AM });
      if (L.stage >= 1) { (t.files || []).forEach(function (f) { out.push({ t: 'turn ' + Math.max(2, L.turn - 1), m: 'edited ' + f[0] + ' (+' + f[1] + ' −' + f[2] + ')', fg: W }); }); }
      if (L.stage >= 1 && L.moving && L.state === 'writing') { out.push({ t: 'turn ' + L.turn, m: L.note.replace(/^Turn \d+: /, ''), fg: W }); }
      if (L.stage >= 2) { out.push({ t: 'server', m: 'format passed', fg: GR }); out.push({ t: 'server', m: 'compile passed, no warnings', fg: GR }); }
      if (t.failedCheck) { out.push({ t: 'server', m: t.failedCheck.toLowerCase(), fg: RO }); }
      if (L.stage >= 3 && !t.failedCheck) { out.push({ t: 'server', m: 'all 5 server checks passed', fg: GR }); }
      if (L.stage >= 4) { out.push({ t: 'proof', m: 'before and after were recorded', fg: GR }); }
      if (L.stage >= 5) { out.push({ t: 'review', m: 'a reviewer on another model found nothing to change', fg: GR }); }
      if (L.asks) { out.push({ t: 'turn ' + L.turn, m: 'asks: ' + (t.asks ? t.asks.text.toLowerCase() : 'may it go on?'), fg: AM }); }
      if (L.state === 'done') { out.push({ t: 'done', m: L.note.toLowerCase(), fg: GR }); }
      if (L.state === 'stopped') { out.push({ t: 'stopped', m: L.note.toLowerCase(), fg: RO }); }
      if (L.state === 'opening') { out.push({ t: 'git', m: 'pushing the branch ' + t.branch, fg: W }); }
      return out;
    };
    D.taskDiff = function (t) {
      var W = '#c9c7d1', GR = '#4fd39f', RO = '#f08aa0', DIM = '#8a877f';
      if (t.id === 't212') { return [{ t: 'file', m: 'lib/mishka_blog/feed.ex   +9 −2', fg: W }, { t: '−', m: '|> Ash.Query.filter(status != :archived)', fg: RO }, { t: '+', m: '|> Ash.Query.filter(status == :published)', fg: GR }, { t: '+', m: '|> Ash.Query.filter(published_at <= now())', fg: GR }, { t: 'file', m: 'test/mishka_blog/feed_test.exs   +5 −1', fg: W }, { t: '+', m: 'test "a signed-out reader never sees a draft" do', fg: GR }, { t: 'total', m: '2 files, 14 lines added, 3 removed', fg: DIM }]; }
      var out = []; var a = 0, r = 0;
      (t.files || []).forEach(function (f) { a += f[1]; r += f[2]; out.push({ t: 'file', m: f[0] + '   +' + f[1] + ' −' + f[2], fg: W }); out.push({ t: '−', m: '# the old lines of this file', fg: RO }); out.push({ t: '+', m: '# the new lines of this file', fg: GR }); });
      if (!out.length) { return [{ t: 'none', m: 'no file was changed yet', fg: DIM }]; }
      out.push({ t: 'total', m: (t.files || []).length + ' files, ' + a + ' lines added, ' + r + ' removed', fg: DIM });
      return out;
    };

    // ---------- connections ----------
    var conn = function (name, title, kind, icon, tone, o) {
      var c = { name: name, title: title, kind: kind, icon: icon, tone: tone, state: 'ok', health: 'Healthy', used: 0, last: 'today', by: 'oscar', added: '21 Oct', secret: 'An API key', ends: 'never', reach: '', calls: 0, refused: 0, usedBy: [], log: [], changes: [], error: null, desc: '' };
      Object.keys(o || {}).forEach(function (k) { c[k] = o[k]; });
      return c;
    };
    D.conns = [
      conn('Anthropic key', 'Anthropic key', 'Model provider', 'spark', 'a', { hosts: 'api.anthropic.com', used: 412, last: '2 min ago', by: 'alex', added: '14 Oct', secret: 'An API key', calls: 14131, reach: 'api.anthropic.com', desc: 'The key that every AI step of this site uses, unless the step runs on your own agent.',
        usedBy: [['publish-post', 'Draft the post', 'model call', '2 min ago', 'ok'], ['comment-moderation', 'Check it against the rules', 'model call', 'seconds ago', 'ok'], ['refund-helper', 'Decide', 'model call', '14:02', 'ok'], ['changelog-writer', 'Write the entry', 'model call', '11:20', 'bad']],
        log: [['14:22', 'Comment moderation · claude-haiku-5-5', 'ok · 410 ms', 'ok'], ['14:21', 'Publish a post from a URL · claude-sonnet-5-5', 'ok · 6.2 s', 'ok'], ['14:02', 'Refund helper · claude-haiku-5-5', 'ok · 380 ms', 'ok'], ['11:20', 'Changelog writer · claude-sonnet-5-5', 'empty answer, twice', 'bad'], ['09:14', 'Daily digest · claude-opus-5-5', 'refused, fell back to claude-sonnet-5-5', 'warn']],
        changes: [['Key added', '14 Oct, Alex Brandt', 'n'], ['Tested', 'Today 09:00, by itself', 'ok']] }),
      conn('GitHub', 'GitHub · mishka-group', 'OAuth app', 'git', 'b', { hosts: 'api.github.com', used: 38, last: '5 min ago', by: 'oscar', added: '21 Oct', secret: 'An OAuth app key', calls: 96, reach: '6 repositories of mishka-group', desc: 'Reads issues and code, opens issues and pull requests, and sends signals when a label is added.',
        usedBy: [['fix-an-issue', 'Open the pull request', 'github.open_pull_request', '09:41', 'bad'], ['nightly-cve', 'Open issues', 'github.create_issue', '02:00', 'ok'], ['changelog-writer', 'Read the commits', 'github.list_commits', '11:20', 'ok'], ['team:release', 'Release watcher, a bot of Release crew', '3 tools', '5 min ago', 'ok']],
        log: [['14:19', 'Release watcher · list issues', 'ok', 'ok'], ['13:58', 'Release watcher · merge a pull request', 'refused by the tool policy', 'bad'], ['09:41', 'Fix an issue · open a pull request', 'ok', 'ok'], ['02:00', 'Nightly CVE check · read 6 lock files', 'ok', 'ok']],
        changes: [['Secret replaced', '21 Oct, Oscar Ribeiro', 'n'], ['Two repositories added', '2 Nov, Oscar Ribeiro', 'n'], ['Tested', 'Today 09:00, by itself', 'ok']] }),
      conn('Telegram', 'Telegram bot', 'Chat channel', 'send', 'g', { hosts: 'api.telegram.org', used: 9, last: '14:18', by: 'oscar', added: '28 Oct', secret: 'A bot token', calls: 212, reach: '@mishka_newsroom_bot', desc: 'The bot account of this site in Telegram. Messages arrive by a webhook with a secret header.',
        usedBy: [['publish-post', 'Starts from a chat message', 'chat trigger', '14:02', 'ok'], ['share-post', 'Post to the channels', 'chat.post', 'seconds ago', 'ok'], ['team:newsroom', 'Newsroom, a team of 4 bots', 'its rooms', '14:18', 'ok']],
        log: [['14:18', 'out · to Lena Fischer · a decision card', 'sent', 'ok'], ['14:15', 'in · Lena Fischer · a link to draft', 'woke Newsroom', 'ok'], ['12:47', 'in · unknown sender · a link with a script', 'refused', 'bad']],
        changes: [['Connected', '28 Oct, Oscar Ribeiro', 'n'], ['Tested', 'Today 09:00, by itself', 'ok']] }),
      conn('Slack', 'Slack workspace', 'Chat channel', 'chat', 'l', { hosts: 'slack.com', used: 6, last: 'yesterday', by: 'oscar', added: '30 Oct', state: 'warn', health: 'Ends in 6 days', secret: 'A bot token and a signing secret', ends: 'in 6 days, on 18 Nov', calls: 148, reach: 'the workspace "mishka"', desc: 'Your own Slack app. Its token was made with an end date.',
        usedBy: [['publish-post', 'Starts from a chat message', 'chat trigger', 'yesterday', 'ok'], ['daily-digest', 'Send it', 'chat.post', '07:31', 'ok'], ['team:support', 'Support desk, a team of 4 bots', 'its rooms', '14:08', 'ok']],
        log: [['14:08', 'in · #support · a mention with a refund question', 'woke Support desk', 'ok'], ['13:31', 'in · the same delivery again', 'dropped, seen before', 'n'], ['12:55', 'in · a request with a wrong signature', 'refused', 'bad']],
        changes: [['Connected', '30 Oct, Oscar Ribeiro', 'n'], ['Warned: the token ends in 7 days', 'Yesterday, by itself', 'warn']] }),
      conn('Discord', 'Discord application', 'Chat channel', 'chat', 'l', { hosts: 'discord.com', used: 2, last: '13:02', by: 'oscar', added: '30 Oct', secret: 'A bot token and a public key', calls: 31, reach: 'the server "Mishka Community"', desc: 'Your own Discord application. Commands and buttons arrive over HTTPS with a signature.',
        usedBy: [['share-post', 'Post to the channels', 'chat.post', '13:02', 'ok'], ['team:newsroom', 'Newsroom, a team of 4 bots', 'its rooms', '11:40', 'ok']],
        log: [['13:02', 'out · #announcements · a teaser', 'sent', 'ok'], ['11:40', 'in · /ask from a linked person', 'woke Newsroom', 'ok'], ['09:15', 'in · a button on a decision card', 'answered', 'ok']],
        changes: [['Connected', '30 Oct, Oscar Ribeiro', 'n'], ['Tested', 'Today 09:00, by itself', 'ok']] }),
      conn('Help desk', 'Help desk', 'Webhook secret', 'link', 'g', { hosts: '', used: 14, last: '14:02', by: 'sara', added: '9 Oct', secret: 'A signing secret', calls: 61, reach: 'tickets of the shop', desc: 'The help desk calls a webhook of this site when a ticket asks for money back. Steps read tickets and answer them.',
        usedBy: [['refund-helper', 'Starts on a support ticket', 'webhook trigger', '14:02', 'ok'], ['refund-helper', 'Answer the customer', 'helpdesk.reply', '13:40', 'ok'], ['team:support', 'Support desk, a team of 4 bots', 'reads tickets', '14:08', 'ok']],
        log: [['14:02', 'in · ticket 88213 asks for a refund', 'started 1 run', 'ok'], ['13:40', 'Refund helper · answer ticket 88207', 'ok', 'ok'], ['11:16', 'in · a request with a wrong signature', 'refused', 'bad']],
        changes: [['Added', '9 Oct, Sara Nilsson', 'n'], ['Tested', 'Today 09:00, by itself', 'ok']] }),
      conn('Warehouse API', 'Warehouse API', 'HTTP key', 'data', 'r', { hosts: 'api.warehouse.example', used: 3, last: '13:45', by: 'sara', added: '2 Sep', state: 'bad', health: 'Refused since 12:45', secret: 'A bearer token', ends: 'ended today at 12:44', calls: 57, refused: 5, reach: 'api.warehouse.example', desc: 'Reads the stock of the warehouse for the shop.',
        error: { since: '12:45', code: '401', title: 'The warehouse refuses this connection since 12:45', text: 'It answers 401: the token has ended. 5 runs of Stock sync failed. The next one is skipped until the connection works again.', raw: 'GET https://api.warehouse.example/v2/stock\n401 Unauthorized\n{"error":"token_expired","expired_at":"2026-11-12T12:44:58Z"}' },
        usedBy: [['stock-sync', 'Fetch the warehouse stock', 'http.request', '13:45', 'bad'], ['gen-25', 'Look it up', 'http.request', 'yesterday', 'ok'], ['gen-14', 'Look it up', 'http.request', '2 days ago', 'ok']],
        log: [['13:45', 'Stock sync · GET /v2/stock', '401 token_expired', 'bad'], ['13:30', 'Stock sync · GET /v2/stock', '401 token_expired', 'bad'], ['13:15', 'Stock sync · GET /v2/stock', '401 token_expired', 'bad'], ['13:00', 'Stock sync · GET /v2/stock', '401 token_expired', 'bad'], ['12:45', 'Stock sync · GET /v2/stock', '401 token_expired', 'bad'], ['12:30', 'Stock sync · GET /v2/stock', 'ok · 212 ms', 'ok']],
        changes: [['Refused for the first time', 'Today 12:45, by itself', 'bad'], ['Secret replaced', '2 Sep, Sara Nilsson', 'n'], ['Added', '2 Sep, Sara Nilsson', 'n']] }),
      conn('CI', 'CI', 'Webhook secret', 'pulse', 'b', { hosts: '', used: 11, last: '14:14', by: 'oscar', added: '21 Oct', secret: 'A signing secret', calls: 44, reach: 'the pipelines of mishka-group', desc: 'CI tells this site when a build passes or fails. The message arrives as a signal.',
        usedBy: [['team:release', 'Release crew, a team of 3 bots', 'signals from CI', '14:14', 'ok'], ['gen-9', 'Read the input', 'signal trigger', '13:02', 'ok']],
        log: [['14:14', 'in · build 2291 passed on mishka_cms_core', 'woke Release crew', 'ok'], ['13:02', 'in · build 2290 failed on mishka_blog', 'started 1 run', 'ok']],
        changes: [['Added', '21 Oct, Oscar Ribeiro', 'n']] }),
      conn('Internal billing API', 'Internal billing API', 'HTTP key', 'coin', 'n', { hosts: 'billing.mishka.example', used: 3, last: '3 days ago', by: 'sara', added: '11 Sep', state: 'paused', health: 'Paused', secret: 'An API key in a header', calls: 0, reach: 'billing.mishka.example', desc: 'Reads invoices. Sara Nilsson paused it on 9 Nov while the billing service moves.',
        usedBy: [['gen-15', 'Look it up', 'http.request', '3 days ago', 'mute'], ['gen-79', 'Look it up', 'http.request', '3 days ago', 'mute'], ['refund-helper', 'Find the order', 'falls back to the shop', '3 days ago', 'ok']],
        log: [['9 Nov', 'paused by Sara Nilsson: the billing service moves', 'paused', 'n'], ['9 Nov', 'Refund helper · GET /invoices/20418', 'ok · 96 ms', 'ok']],
        changes: [['Paused', '9 Nov, Sara Nilsson', 'warn'], ['Added', '11 Sep, Sara Nilsson', 'n']] })
    ];
    D.CONNST = { ok: ['Healthy', 'ok'], warn: ['Ends soon', 'warn'], bad: ['Refused', 'bad'], paused: ['Paused', 'mute'], testing: ['Testing…', 'info'], gone: ['Removed', 'bad'] };
    D.connList = function (S) {
      var gone = S.connGone || {};
      var made = (S.newConns || []).map(function (m) { return conn(m.name, m.name, m.kind, 'key', 'l', { used: 0, last: 'never', by: 'alex', added: 'just now', secret: m.secret, ends: m.ends || 'never', calls: 0, reach: m.reach || 'not limited', desc: m.desc || 'Added just now. No step uses it yet.', isNew: true, changes: [['Added', 'Just now, by you', 'n']] }); });
      var cfg = S.connCfg || {};
      return made.concat(D.conns).filter(function (c) { return !gone[c.name]; }).map(function (c) { var n = cfg[c.name] && cfg[c.name].name; if (!n) { return c; } var o = {}; Object.keys(c).forEach(function (k) { o[k] = c[k]; }); o.title = String(n).trim(); return o; });
    };
    D.connNames = function (name) {
      var parts = String(name || '').split(',').map(function (p) { return p.trim(); }).filter(Boolean);
      return parts.length ? parts : ['GitHub'];
    };
    D.conn = function (name, S) {
      var q = slug(name); var all = D.connList(S || {}).concat(D.conns);
      var hit = all.filter(function (c) { return slug(c.name) === q || slug(c.title) === q; })[0] || all.filter(function (c) { return q && (slug(c.title).indexOf(q) >= 0 || q.indexOf(slug(c.name)) >= 0); })[0];
      if (hit) { return hit; }
      return conn(String(name), String(name), 'HTTP key', 'key', 'n', { used: 1, last: 'today', by: 'oscar', added: 'this month', secret: 'An API key', calls: 12, reach: 'not limited', desc: 'Named credentials of this site.', generic: true,
        usedBy: [['gen-3', 'Look it up', 'http.request', 'today', 'ok']], log: [['12:10', 'a step called it', 'ok · 180 ms', 'ok']], changes: [['Added', 'this month, Oscar Ribeiro', 'n']] });
    };
    D.connLive = function (c, S, T, st) {
      var fixed = (S.connFix || {})[c.name]; var paused = (S.connPause || {})[c.name]; var gone = (S.connGone || {})[c.name];
      var state = c.state; var health = c.health;
      if (fixed && c.state !== 'paused') { state = 'ok'; health = 'Healthy'; }
      if (paused === true) { state = 'paused'; health = 'Paused by you'; }
      if (paused === false && c.state === 'paused') { state = 'ok'; health = 'Healthy'; }
      if (gone) { state = 'gone'; health = 'Removed'; }
      return { state: state, health: health, fixed: !!fixed };
    };

    // ---------- providers and model jobs ----------
    D.providers = [
      { id: 'anthropic', name: 'Anthropic', a: 'A', tone: 'a', on: true, sub: '4 models · the default', conn: 'Anthropic key', spend: 271.40, calls: 14131, refusals: 3, cache: '71%', address: 'api.anthropic.com',
        models: [['claude-fable-5-2', 'Claude Fable 5.2', 'The hardest work', 'Hardest work', 15, 75, 96, true], ['claude-opus-5-5', 'Claude Opus 5.5', 'Strong and careful', 'Default, Judge', 5, 25, 1844, true], ['claude-sonnet-5-5', 'Claude Sonnet 5.5', 'Good writing at a fair price', 'Writing', 3, 15, 2311, true], ['claude-haiku-5-5', 'Claude Haiku 5.5', 'Fast and cheap', 'Fast and cheap', 1, 5, 9880, true]] },
      { id: 'openai', name: 'OpenAI', a: 'O', tone: 'g', on: true, sub: '2 models', conn: 'OpenAI key', spend: 26.70, calls: 212, refusals: 0, cache: '38%', address: 'api.openai.com',
        models: [['openai-large', 'GPT, the large model', 'A second opinion', 'no job, chosen on 2 steps', 2.5, 10, 64, true], ['openai-small', 'GPT, the small model', 'Cheap bulk work', 'no job, chosen on 1 step', 0.25, 1, 148, true]] },
      { id: 'google', name: 'Google', a: 'G', tone: 'b', on: false, sub: 'no key yet', conn: '', spend: 0, calls: 0, refusals: 0, cache: 'n/a', address: 'generativelanguage.googleapis.com', models: [], need: 'key' },
      { id: 'local', name: 'A model on your server', a: 'L', tone: 'n', on: false, sub: 'no address yet', conn: '', spend: 0, calls: 0, refusals: 0, cache: 'n/a', address: '', models: [], need: 'address' }
    ];
    D.JOBS = [
      ['default', 'Default', 'any AI step that does not choose', 'spark', 'l', 'claude-opus-5-5', 2, 'claude-sonnet-5-5', 1204],
      ['fast', 'Fast and cheap', 'classify, extract, route', 'bolt', 'g', 'claude-haiku-5-5', 1, 'claude-sonnet-5-5', 9880],
      ['writing', 'Writing', 'drafts and replies', 'edit', 'a', 'claude-sonnet-5-5', 2, 'claude-opus-5-5', 2311],
      ['hard', 'Hardest work', 'planning and long agent steps', 'trend', 'b', 'claude-fable-5-2', 3, 'claude-opus-5-5', 96],
      ['judge', 'Judge', 'must differ from the writer', 'beaker', 'r', 'claude-opus-5-5', 2, 'stop', 640]
    ];
    D.EFFORT = ['low', 'medium', 'high', 'max'];
    D.allModels = function (S) { var out = []; D.providerList(S).forEach(function (p) { if (p.on) { p.models.forEach(function (m) { out.push([m[0], m[0] + ' · ' + p.name]); }); } }); return out; };
    D.providerList = function (S) {
      var added = S.provOn || {}; var off = S.provOff || {};
      return D.providers.map(function (p) { var o = {}; Object.keys(p).forEach(function (k) { o[k] = p[k]; });
        if (added[p.id] && !p.on) { o.on = true; o.sub = p.id === 'local' ? '1 model · added just now' : '2 models · added just now'; o.conn = p.name + ' key'; o.isNew = true;
          o.models = p.id === 'local' ? [['local-model', added[p.id].model || 'The model at your address', 'Runs on your own hardware', 'no job yet', 0, 0, 0, true]] : [['gemini-large', 'Gemini, the large model', 'A second opinion', 'no job yet', 1.25, 10, 0, true], ['gemini-small', 'Gemini, the small model', 'Cheap bulk work', 'no job yet', 0.1, 0.4, 0, true]]; }
        if (off[p.id]) { o.on = false; o.paused = true; o.sub = 'turned off by you'; }
        return o; }).concat(added.other ? [{ id: 'other', name: added.other.name || 'Another provider', a: String(added.other.name || 'P').charAt(0).toUpperCase(), tone: 'n', on: !off.other, paused: !!off.other, sub: off.other ? 'turned off by you' : '1 model · added just now', conn: (added.other.name || 'Another provider') + ' key', spend: 0, calls: 0, refusals: 0, cache: 'n/a', address: (added.other.address || '').replace(/^https?:\/\//, ''), isNew: true,
          models: [['custom-model', 'The model at that address', 'Speaks the OpenAI API', 'no job yet', 0, 0, 0, true]] }] : []);
    };
    D.provider = function (name, S) {
      var q = slug(name); var all = D.providerList(S || {});
      var hit = all.filter(function (p) { return p.id === q || slug(p.name) === q; })[0] || all.filter(function (p) { return q && (q.indexOf(p.id) >= 0 || p.models.some(function (m) { return slug(m[0]) === q || slug(m[1]) === q || q.indexOf(slug(m[1])) >= 0; })); })[0];
      if (!hit && /claude/.test(q)) { hit = all[0]; }
      if (!hit && /gpt|openai/.test(q)) { hit = all[1]; }
      if (!hit && /gemini|google/.test(q)) { hit = all[2]; }
      if (hit) { return hit; }
      var g = { id: q || 'provider', name: String(name), a: String(name).charAt(0).toUpperCase(), tone: 'n', on: false, sub: 'not connected', conn: '', spend: 0, calls: 0, refusals: 0, cache: 'n/a', address: '', models: [], need: 'key', generic: true };
      var added = ((S || {}).provOn || {})[g.id]; var isOff = ((S || {}).provOff || {})[g.id];
      if (added) { g.on = !isOff; g.paused = !!isOff; g.isNew = true; g.conn = g.name + ' key'; g.sub = '1 model · added just now'; g.models = [['custom-model', 'The model of ' + g.name, 'Added by hand', 'no job yet', 0, 0, 0, true]]; }
      return g;
    };
    // A model name as other pages write it ("Claude Sonnet 5.5 (draft)") to what Settings knows about it.
    D.modelInfo = function (label) {
      var clean = String(label || '').replace(/\s*\(.*\)\s*$/, '').trim(); var q = slug(clean);
      if (/claude-code|codex|opencode/.test(q)) { return { name: clean, agent: true, text: clean + ' is a coding agent, not a model key. It runs on the server runner or on a paired machine.' }; }
      var found = null;
      D.providers.forEach(function (p) { p.models.forEach(function (m) { if (slug(m[1]) === q || slug(m[0]) === q) { found = { name: m[1], id: m[0], provider: p.name, jobs: m[3] }; } }); });
      if (found) { return { name: found.name, agent: false, text: found.name + ' (' + found.id + ') comes from ' + found.provider + '. Here it does: ' + found.jobs + '.' }; }
      return { name: clean, agent: false, text: clean + ' is not one of the models of this site. Add its provider to use it.' };
    };

    // ---------- plugins ----------
    var plug = function (id, title, adds, events, icon, tone, used, usedN, page, o) {
      var p = { id: id, title: title, adds: adds, events: events, icon: icon, tone: tone, used: used, usedN: usedN, page: page, core: false, optional: false, version: '0.0.1', gives: [], fields: [], usedBy: [] };
      Object.keys(o || {}).forEach(function (k) { p[k] = o[k]; });
      return p;
    };
    D.plugins = [
      plug('mishka_automation', 'The engine', 'Workflows, runs, decisions, 4 core steps and 4 triggers', [], 'flow', 'l', 'all 1,040 workflows', 1040, 'Workflows', { core: true, version: 'core',
        gives: [['Step types', 'Map data, Condition, Wait, A person decides'], ['Triggers', 'By hand, a schedule, a webhook, a CMS event'], ['Events it offers', 'automation:steps, automation:triggers, automation:step:before_run, automation:step:after_run, automation:step:on_error'], ['Admin pages', 'Overview, Workflows, Runs, Decisions, Templates, Settings']],
        usedBy: ['order-confirmation', 'welcome-email', 'stock-sync'] }),
      plug('mishka_automation_ai', 'AI steps and budgets', '5 step types, model providers, usage rows and budgets', ['automation:steps', 'automation:models'], 'spark', 'l', '412 workflows', 412, 'Library', {
        gives: [['Step types', 'Ask a model, Extract, Classify, Agent with tools, Judge'], ['Hooks', 'Budget gate (before), Build the prompt (before), Post the cost (after), Use the fallback model (on error)'], ['Events it offers', 'automation:models'], ['Admin pages', 'Settings: Models and providers']],
        fields: [{ k: 'cache', label: 'Use the prompt cache', kind: 'toggle', val: true, note: 'A repeated start of a prompt is read from the cache of the provider. It lowers the cost.' }, { k: 'think', label: 'Thinking', kind: 'select', val: 'effort', opts: [['effort', 'Adaptive, set by the effort of the job'], ['off', 'Off']] }, { k: 'out', label: 'Longest answer', kind: 'num', unit: 'tokens', val: 8000, min: 256, max: 64000 }, { k: 'keep', label: 'Keep usage rows for', kind: 'num', unit: 'days', val: 400, min: 30, max: 3650, help: 'Budgets and the ledger are counted from these rows.' }],
        usedBy: ['publish-post', 'comment-moderation', 'refund-helper', 'share-post'] }),
      plug('mishka_automation_mcp', 'MCP hub and CMS tools', 'The hub address, 24 CMS tools and the assistant in the builder', ['routes(:api)'], 'plug', 'b', '61 workflows', 61, 'Hub', {
        gives: [['Tools', '24 CMS tools: pages, posts, media, users, settings'], ['Routes', 'The hub address /mcp, through routes(:api)'], ['Admin pages', 'MCP hub, Steps tools and skills'], ['Other', 'The assistant in the builder']],
        fields: [{ k: 'rate', label: 'Calls each minute, per caller', kind: 'num', unit: 'calls', val: 120, min: 10, max: 6000 }, { k: 'search', label: 'Use tool search above', kind: 'num', unit: 'tools', val: 20, min: 5, max: 200, help: 'With more tools than this, an agent searches for a tool and does not get the whole list.' }, { k: 'breaker', label: 'Turn a server off after', kind: 'num', unit: 'failed calls in a row', val: 5, min: 2, max: 50, span: 2 }],
        usedBy: ['fix-an-issue', 'nightly-cve'] }),
      plug('mishka_automation_knowledge', 'Second brain', 'Notes, search by meaning, 2 step types and a tool for agents', ['automation:memory', 'automation:steps'], 'book', 'g', '138 workflows', 138, 'Knowledge', {
        gives: [['Step types', 'Read from memory, Write to memory'], ['Tools', 'knowledge.search for agents'], ['Hooks', 'Add notes and lessons (before), Write memory (after)'], ['Admin pages', 'Knowledge']],
        fields: [{ k: 'scope', label: 'A new note starts as', kind: 'select', val: 'project', opts: [['user', 'Yours alone'], ['project', 'Its project'], ['site', 'The whole site']] }, { k: 'piece', label: 'Size of one piece', kind: 'num', unit: 'tokens', val: 400, min: 100, max: 2000 }, { k: 'old', label: 'Mark a note old after', kind: 'num', unit: 'days', val: 180, min: 7, max: 3650 }],
        usedBy: ['publish-post', 'fix-an-issue'] }),
      plug('mishka_automation_channels', 'Chat channels', 'The shared base for chat platforms: accounts, rooms, linking and rules', ['automation:channels', 'automation:triggers'], 'chat', 'g', '27 workflows', 27, 'Bots', {
        gives: [['Triggers', 'A chat message'], ['Hooks', 'Tell the channel (after)'], ['Events it offers', 'automation:channels'], ['Admin pages', 'Bots: the platform cards, one social channel, connect a platform']],
        fields: [{ k: 'code', label: 'A link code works for', kind: 'num', unit: 'minutes', val: 10, min: 1, max: 1440 }, { k: 'guest', label: 'A person who is not linked', kind: 'select', val: 'answer', opts: [['answer', 'Is answered, cannot give work'], ['ignore', 'Is not answered']] }],
        usedBy: ['publish-post', 'share-post', 'daily-digest'] }),
      plug('mishka_automation_telegram', 'Telegram', 'A channel plugin: the Telegram bot account of a site', ['automation:channels'], 'send', 'b', '9 workflows', 9, 'Bots', { gives: [['Channel', 'Telegram: private chats, groups and channels'], ['Arrives by', 'A webhook with a secret header']], fields: [{ k: 'listen', label: 'A new bot hears', kind: 'select', span: 2, val: 'narrow', opts: [['narrow', 'Only what is meant for it'], ['wide', 'Every message of its groups']] }], usedBy: ['publish-post', 'share-post'] }),
      plug('mishka_automation_slack', 'Slack', 'A channel plugin: your own Slack app', ['automation:channels'], 'chat', 'l', '6 workflows', 6, 'Bots', { gives: [['Channel', 'Slack: mentions and direct messages'], ['Arrives by', 'The Events API with a signature']], fields: [{ k: 'thread', label: 'Answer in the thread that asked', kind: 'toggle', val: true, note: 'An answer never lands in the channel itself.' }], usedBy: ['publish-post', 'daily-digest'] }),
      plug('mishka_automation_discord', 'Discord', 'A channel plugin: commands and buttons, mentions as a setting', ['automation:channels'], 'chat', 'l', '2 workflows', 2, 'Bots', { gives: [['Channel', 'Discord: /ask, /link, a command on a message, buttons'], ['Arrives by', 'Interactions over HTTPS with a signature']], fields: [{ k: 'listen', label: 'A new bot hears', kind: 'select', span: 2, val: 'narrow', opts: [['narrow', 'Commands and buttons'], ['wide', 'Also mentions and direct messages']] }], usedBy: ['share-post'] }),
      plug('mishka_automation_bots', 'Role bots', 'Bots in teams, wake reasons, handoffs and their budgets', ['automation:run:before_start'], 'bot', 'a', '12 bots', 12, 'Bots', {
        gives: [['Hooks', 'Wake limits and holds (before a run starts)'], ['Admin pages', 'Bots, a team, a bot'], ['Other', 'The mailbox of a team, service accounts for bots']],
        fields: [{ k: 'wakes', label: 'Wakes a day, for one bot', kind: 'num', unit: 'wakes', val: 60, min: 1, max: 1000 }, { k: 'depth', label: 'A handoff goes at most', kind: 'num', unit: 'bots deep', val: 2, min: 1, max: 5 }, { k: 'stuck', label: 'Stop a bot after', kind: 'num', unit: 'wakes on one item with no progress', val: 3, min: 2, max: 10, span: 2 }],
        usedBy: [] }),
      plug('mishka_automation_coding', 'Coding agents', 'The agent.session step, the runner and the task tools', ['automation:steps'], 'git', 'b', '19 workflows', 19, 'Agents', {
        gives: [['Step types', 'A coding agent session'], ['Tools', 'tasks.list, tasks.claim, tasks.context, tasks.progress, tasks.ask, tasks.submit'], ['Admin pages', 'Coding agents, a task, a paired machine'], ['Other', 'The runner release, pairing of machines']],
        fields: [{ k: 'box', label: 'Sandbox by default', kind: 'seg', span: 2, val: 'container', opts: [['container', 'Container'], ['gvisor', 'gVisor'], ['microvm', 'microVM']], help: 'Untrusted work, such as a pull request from outside, always runs in gVisor or a microVM.' }, { k: 'rounds', label: 'Fix rounds after a failed check', kind: 'num', unit: 'rounds', val: 2, min: 0, max: 5 }, { k: 'wait', label: 'A step waits for a machine', kind: 'num', unit: 'hours', val: 2, min: 0, max: 72 }],
        usedBy: ['fix-an-issue'] }),
      plug('mishka_automation_checks', 'Checks and learning', '3 check packs, the eval set and lessons', ['automation:checks'], 'beaker', 'a', '203 workflows', 203, 'Checks', {
        gives: [['Check packs it runs', 'Elixir, JS and TypeScript, Content. Each pack comes from its own small plugin'], ['Hooks', 'Run the checks (after)'], ['Events it offers', 'automation:checks'], ['Admin pages', 'Checks and learning, Evals']],
        fields: [{ k: 'differ', label: 'A judge must use another model than the writer', kind: 'toggle', val: true, note: 'A model that grades its own work passes too much.' }, { k: 'lesson', label: 'A lesson goes live', kind: 'select', val: 'person', opts: [['person', 'After a person approves it'], ['evals', 'By itself, when the evals pass']] }],
        usedBy: ['publish-post', 'fix-an-issue', 'share-post'] }),
      plug('mishka_automation_trust', 'Autonomy levels', 'Gates, the ledger and the blocklist', ['automation:step:before_run'], 'shield', 'r', 'all 1,040 workflows', 1040, 'Trust', {
        gives: [['Hooks', 'Level gate: may it run alone? (before)'], ['Admin pages', 'Trust and budgets'], ['Other', 'The ledger of every outside action, the list of actions that are never allowed']],
        fields: [{ k: 'clean', label: 'Runs that must finish well before it may ask to go up', kind: 'num', unit: 'runs', val: 30, min: 5, max: 500, span: 2 }, { k: 'drop', label: 'Drop a level after', kind: 'num', unit: 'failed runs in a row', val: 3, min: 1, max: 20, span: 2 }],
        usedBy: ['fix-an-issue', 'publish-post', 'order-confirmation'] }),
      plug('mishka_automation_jizoku', 'Jizoku engine', 'Optional. Another engine, for graphs without loops', ['optional'], 'cog', 'n', 'no workflow yet', 0, 'Workflows', { optional: true, offByDefault: true,
        gives: [['Engine', 'Runs a workflow that has no loop on jizoku'], ['Other', 'Nothing else changes: the same steps, checks and pages']],
        fields: [{ k: 'use', label: 'Use it for', kind: 'select', span: 2, val: 'ask', opts: [['ask', 'Workflows that choose it in their settings'], ['all', 'Every workflow without a loop']] }], usedBy: [] })
    ];
    D.plugOff = function (S) { var o = { mishka_automation_jizoku: true }; var s = S.plugOff || {}; Object.keys(s).forEach(function (k) { o[k] = s[k]; }); return o; };
    D.plugin = function (name) {
      var q = slug(name);
      var hit = D.plugins.filter(function (p) { return slug(p.id) === q || slug(p.title) === q; })[0] || D.plugins.filter(function (p) { return q && (slug(p.title).indexOf(q) >= 0 || slug(p.id).indexOf(q) >= 0 || q.indexOf(slug(p.title)) >= 0); })[0];
      if (hit) { return hit; }
      return plug(q.replace(/-/g, '_') || 'plugin', String(name), 'A plugin adds its parts through installer events', [], 'plug', 'n', 'nothing here', 0, 'Settings', { generic: true, gives: [['Other', 'What it adds is listed here once it is installed']], fields: [] });
    };

    // ---------- limits, triggers, signals, hooks, roles ----------
    D.LIMITS = [
      ['rounds', 'Rounds in one AI agent step', 'then the step stops and says why', 12, 'rounds', 1, 50],
      ['loop', 'Items in one loop', 'every loop has a cap', 50, 'items', 1, 1000],
      ['fix', 'Fix rounds after a failed check', 'then a person takes over', 2, 'rounds', 0, 5],
      ['long', 'Longest run', 'a waiting decision does not count', 2, 'hours', 1, 72],
      ['atonce', 'Runs at once on this site', 'the automation job queue', 20, 'runs', 1, 200],
      ['card', 'A decision card ends after', 'then the run stops, it is never approved; the same value as in Decisions, "Reminders and end times"', 24, 'hours', 1, 720],
      ['journal', 'Keep the journal for', 'run rows stay, step details are trimmed', 90, 'days', 7, 730],
      ['evalkeep', 'Keep eval results for', 'the results of every run of a suite', 365, 'days', 30, 730],
      ['casekeep', 'Keep a removed eval case for', 'then it is gone for good', 90, 'days', 7, 365],
      ['hub', 'Hub calls each minute, per caller', 'then a clear refusal with the time to wait', 120, 'calls', 10, 6000]
    ];
    D.TRIGKIND = [
      ['manual', 'By hand', 112, 'A button in the admin, one API call, or a word in a chat.', 'POST /api/automation/runs', 'play', 'l'],
      ['schedule', 'On a schedule', 318, 'A cron line for each workflow, kept by the job queue.', 'every weekday at 09:40', 'cal', 'g'],
      ['webhook', 'A webhook', 96, 'Another service calls an address of this site. The signature is checked on the raw body.', '/webhooks/automation/<token>', 'link', 'b'],
      ['event', 'A CMS event', 452, 'Any "after" event of the CMS or of an extension.', 'mishka_blog:post:after_publish', 'bolt', 'a'],
      ['chat', 'A chat message', 27, 'Someone writes to a team of bots in a connected platform.', 'team: Newsroom · a link in a message', 'chat', 'g'],
      ['signal', 'A signal', 35, 'A connected service reports something, like a label on an issue.', 'github: issues.labeled · agent:fix', 'pulse', 'l']
    ];
    D.SIGNALS = [
      ['cms · mishka_blog:post:after_publish', 'started 2 runs', 'ok', 'event', 'share-post'], ['webhook · github push, id seen before', 'started nothing', 'mute', 'webhook', ''], ['webhook · payment refund, bad signature', 'refused', 'bad', 'webhook', ''],
      ['schedule · every 15 minutes · Stock sync', 'skipped: its connection is refused', 'warn', 'schedule', 'stock-sync'], ['chat · Telegram, a link for Newsroom', 'started 1 run', 'ok', 'chat', 'publish-post'], ['manual · Lena Fischer, Weekly site audit', 'it is paused, started nothing', 'warn', 'manual', 'weekly-audit'],
      ['cms · mishka_document:page:after_update', 'no trigger matched', 'mute', 'event', ''], ['signal · github issue labelled "agent:fix"', 'started 1 run', 'ok', 'signal', 'fix-an-issue'], ['cms · mishka_blog:comment:after_create', 'started 1 run', 'ok', 'event', 'comment-moderation'],
      ['schedule · every 10 minutes', 'already running, skipped', 'mute', 'schedule', ''], ['chat · Slack #support, a mention', 'woke 1 bot', 'ok', 'chat', ''], ['cms · shop:order:after_paid', 'started 1 run', 'ok', 'event', 'order-confirmation'],
      ['webhook · help desk, ticket 88213', 'started 1 run', 'ok', 'webhook', 'refund-helper'], ['signal · CI, build 2291 passed', 'woke 1 bot', 'ok', 'signal', '']
    ];
    D.HOOKS = {
      before: [['Permission and site', 'the engine', true, true], ['Level gate: may it run alone?', 'trust plugin', true, false], ['Budget gate', 'ai plugin', true, false], ['Add notes and lessons', 'knowledge plugin', true, false], ['Build the prompt', 'ai plugin', true, false]],
      after: [['Run the checks', 'checks plugin', true, false], ['Save the output', 'the engine', true, true], ['Post the cost', 'ai plugin', true, false], ['Write memory', 'knowledge plugin', true, false], ['Tell the channel', 'channels plugin', false, false]],
      error: [['Retry with backoff', 'the engine', true, true], ['Use the fallback model', 'ai plugin', true, false], ['Undo the finished steps', 'the engine', true, true], ['Ask a person', 'the engine', true, true]]
    };
    D.HOOKEV = { before: ['Before the step', 'automation:step:before_run'], after: ['After the step', 'automation:step:after_run'], error: ['If it fails', 'automation:step:on_error'] };
    D.ABIL = [['see', 'See workflows and runs'], ['run', 'Run by hand'], ['answer', 'Answer decision cards'], ['edit', 'Change a draft'], ['publish', 'Publish and pause'], ['raise', 'Raise a level or a budget'], ['settings', 'Change these settings']];
    D.ROLES = [
      ['viewer', 'Viewer', 'Looks, changes nothing', ['see'], 2], ['runner', 'Runner', 'Starts runs and answers cards', ['see', 'run', 'answer'], 3], ['editor', 'Editor', 'Builds and changes drafts', ['see', 'run', 'answer', 'edit'], 4],
      ['publisher', 'Publisher', 'Puts a workflow live in its project', ['see', 'run', 'answer', 'edit', 'publish'], 4], ['owner', 'Site owner', 'Everything, on this site', ['see', 'run', 'answer', 'edit', 'publish', 'raise', 'settings'], 1]
    ];
    D.PERMKEYS = [
      ['open', 'Open Automation', 'admin:dashboard:automation', ['Owners', 'Editors', 'Developers'], 'eye', 'l'],
      ['api', 'Use the API and the hub', 'admin:api:automation', ['Owners', 'Developers', '4 access keys'], 'plug', 'b'],
      ['bots', 'Bots, as service accounts', '12 accounts, each with its own role', ['Seen in the activity log', 'Keys revoked when ended'], 'bot', 'g']
    ];
    D.FACTORY = [
      ['issue-to-pr', 'Issue to pull request', 'Reproduce, the smallest fix, evidence before and after, then a person.', 'git', 'l', 'tahahhc', '14 runs this week'],
      ['pr-babysitter', 'Pull request babysitter', 'Watches comments and CI, and answers or fixes what it can.', 'eye', 'b', 'tcach', '31 runs this week'],
      ['cve-watch', 'CVE watch', 'Matches advisories to the lock files and ends in a pull request.', 'shield', 'r', 'tccah', '7 runs this week'],
      ['post-deploy', 'Post-deploy check', 'Checks the live site after a deploy. A failure comes back as a new signal.', 'pulse', 'g', 'tcct', '22 runs this week'],
      ['dedupe', 'De-duplicate first', 'Looks for an open task or pull request before anyone builds it twice.', 'copy', 'a', 'tac', '58 runs this week']
    ];
    D.REPOS = ['mishka_blog', 'mishka_cms_core', 'mishka_gervaz', 'mishka_chelekom', 'mishka_document', 'mishka_installer', 'mishka_cms_builder', 'guarded_struct'];
  })();
