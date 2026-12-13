// One sample world for every page. Names and numbers must agree across pages, so they live here.
// makeData() is called once per page; D.sim(T, S) gives the live values T seconds after the shared start.
function makeData() {
  var G = '#1f9d6b', A = '#e0a23a', R = '#c8546d', N = '#e4e2dc', I = '#6d69e6';
  var D = {};
  D.sites = [['mishka', 'mishka.tools', 1040], ['shop', 'shop.mishka.tools', 318], ['docs', 'docs.mishka.tools', 54]];
  D.projects = [['Content', 312], ['Commerce', 248], ['Support', 164], ['Engineering', 131], ['Marketing', 118], ['Operations', 67]];
  D.counts = { all: 1040, ok: 902, run: 37, wait: 5, fail: 9, pause: 14, draft: 73 };
  // The workflows that ask to go up a level: request id, workflow, from, to. The same ids as the requests on Trust and budgets.
  D.RAISES = [['r1', 'publish-post', 2, 3], ['r2', 'weekly-audit', 2, 3]];
  D.levels = [[1, 'Level 1', 'Asks every time', 212], [2, 'Level 2', 'Asks before outside actions', 541], [3, 'Level 3', 'Asks only when unsure', 239], [4, 'Level 4', 'Runs alone, reports after', 48]];
  D.STATE = {
    fail: { label: 'Failing', bg: '#fbeef1', fg: '#a23a52', dot: R, bd: '#f0d5dc' },
    wait: { label: 'Waiting for you', bg: '#fdf3dc', fg: '#8a5a00', dot: A, bd: '#f0e1b8' },
    run: { label: 'Running', bg: '#f2f1fc', fg: '#4f4bcc', dot: I, bd: '#dcdaf7' },
    ok: { label: 'Healthy', bg: '#edf7f1', fg: '#177a53', dot: G, bd: '#cfe9dc' },
    pause: { label: 'Paused', bg: '#f2f1ec', fg: '#5c5a54', dot: '#a8a5a0', bd: '#e4e2dc' },
    draft: { label: 'Draft', bg: '#f2f1ec', fg: '#5c5a54', dot: '#d6d3cb', bd: '#e4e2dc' }
  };
  D.KIND = {
    auto: ['Automation', '#f2f1ec', '#5c5a54', 'bolt'], ai: ['AI step', '#f2f1fc', '#4f4bcc', 'spark'], tool: ['Tool call', '#eef1fb', '#3d55b8', 'plug'], check: ['Check', '#e9f6ef', '#177a53', 'shield'],
    human: ['A person decides', '#fdf3dc', '#8a5a00', 'user'], agent: ['Coding agent', '#eeedfb', '#4f4bcc', 'code'], branch: ['Condition', '#f2f1ec', '#5c5a54', 'branch']
  };
  D.TRIGGER = {
    manual: ['By hand', 'play'], schedule: ['On a schedule', 'clock'], webhook: ['A webhook', 'link'], event: ['A CMS event', 'bolt'], chat: ['A chat message', 'chat'], signal: ['A signal', 'pulse']
  };
  D.people = [
    { id: 'lena', name: 'Lena Fischer', role: 'Editor · owns Content', project: 'Content', may: ['Publisher in Content', 'Open Automation', 'Blog · publish', 'Raise to level 3'], made: ['14 workflows', '2 bots', '212 notes'], runs: 1120, spend: [41.20, 80], answered: 38, waiting: 2, seen: 'active now', maker: true, approver: true, agent: 'own agent: Lena’s MacBook' },
    { id: 'oscar', name: 'Oscar Ribeiro', role: 'Developer · owns Engineering', project: 'Engineering', may: ['Publisher in Engineering', 'Open Automation', 'API and the hub', 'Pair a machine'], made: ['22 workflows', '3 bots', '96 notes'], runs: 640, spend: [118.40, 150], answered: 21, waiting: 1, seen: '12 min ago', maker: true, approver: true, agent: 'own agent: Oscar’s laptop' },
    { id: 'sara', name: 'Sara Nilsson', role: 'Commerce manager', project: 'Commerce', may: ['Publisher in Commerce', 'Open Automation', 'Commerce · refunds'], made: ['9 workflows', '1 bot', '40 notes'], runs: 310, spend: [12.80, 40], answered: 17, waiting: 1, seen: '1 h ago', maker: true, approver: true, agent: '' },
    { id: 'mina', name: 'Mina Park', role: 'Docs writer', project: 'Content', may: ['Editor in Content', 'Open Automation', 'Documents · publish'], made: ['3 workflows', '1 bot', '61 notes'], runs: 140, spend: [6.40, 30], answered: 9, waiting: 1, seen: '2 h ago', maker: true, approver: true, agent: '' },
    { id: 'jonas', name: 'Jonas Weber', role: 'Marketing', project: 'Marketing', may: ['Runner in Marketing', 'Open Automation'], made: ['6 workflows', '28 notes'], runs: 95, spend: [8.10, 30], answered: 4, waiting: 0, seen: 'yesterday', maker: true, approver: true, agent: '' },
    { id: 'alex', name: 'Alex Brandt', role: 'Site owner', project: 'Operations', may: ['Every role, as the owner', 'Raise a budget', 'Raise to level 4'], made: ['1 workflow', '5 notes'], runs: 12, spend: [1.90, 250], answered: 3, waiting: 1, seen: 'today', maker: true, approver: true, agent: '' },
    { id: 'tara', name: 'Tara Singh', role: 'Support lead', project: 'Support', may: ['Publisher in Support', 'Open Automation'], made: ['11 workflows', '1 bot', '74 notes'], runs: 420, spend: [9.60, 40], answered: 0, waiting: 0, seen: '20 min ago', maker: true, approver: false, agent: '' },
    { id: 'ben', name: 'Ben Okafor', role: 'Developer', project: 'Engineering', may: ['Editor in Engineering', 'Open Automation', 'API and the hub'], made: ['8 workflows', '31 notes'], runs: 205, spend: [22.30, 60], answered: 0, waiting: 0, seen: '3 h ago', maker: true, approver: false, agent: '' },
    { id: 'yuki', name: 'Yuki Tanaka', role: 'Shop editor', project: 'Commerce', may: ['Editor in Commerce', 'Open Automation'], made: ['4 workflows', '12 notes'], runs: 88, spend: [2.10, 20], answered: 0, waiting: 0, seen: 'yesterday', maker: true, approver: false, agent: '' },
    { id: 'paul', name: 'Paul Meyer', role: 'Support agent', project: 'Support', may: ['Runner in Support'], made: ['nothing yet'], runs: 61, spend: [0.90, 10], answered: 0, waiting: 0, seen: '5 h ago', maker: false, approver: false, agent: '' },
    { id: 'rosa', name: 'Rosa Lima', role: 'Designer', project: 'Marketing', may: ['Runner in Marketing'], made: ['nothing yet'], runs: 17, spend: [0.40, 10], answered: 0, waiting: 0, seen: '2 days ago', maker: false, approver: false, agent: '' },
    { id: 'karim', name: 'Karim Aziz', role: 'Operations', project: 'Operations', may: ['Runner in Operations'], made: ['nothing yet'], runs: 9, spend: [0.20, 10], answered: 0, waiting: 0, seen: '4 days ago', maker: false, approver: false, agent: '' },
    { id: 'emma', name: 'Emma Lind', role: 'Finance', project: 'Operations', may: ['Viewer in Operations'], made: ['nothing yet'], runs: 0, spend: [0, 10], answered: 0, waiting: 0, seen: 'last week', maker: false, approver: false, agent: '' },
    { id: 'nora', name: 'Nora Hale', role: 'Viewer', project: 'Content', may: ['Viewer in Content'], made: ['nothing yet'], runs: 0, spend: [0, 10], answered: 0, waiting: 0, seen: '3 days ago', maker: false, approver: false, agent: '' }
  ];
  D.person = function (id) { return D.people.filter(function (p) { return p.id === id; })[0] || (D.others || []).filter(function (p) { return p.id === id; })[0] || D.people[0]; };

  var wf = function (id, name, project, owner, level, state, trig, steps, o) {
    var w = { id: id, name: name, project: project, owner: owner, level: level, state: state, trig: trig, steps: steps.map(function (s) { return { name: s[0], kind: s[1], note: s[2] || '' }; }) };
    Object.keys(o).forEach(function (k) { w[k] = o[k]; });
    return w;
  };
  D.workflows = [
    wf('fix-an-issue', 'Fix an issue', 'Engineering', 'oscar', 1, 'fail', { kind: 'signal', text: 'Starts on a GitHub label', detail: 'The label "agent:fix" on an issue of mishka-group/mishka_cms_core', conn: 'GitHub' },
      [['Read the issue', 'auto'], ['Find the code', 'ai', 'searches the repository'], ['Plan the fix', 'ai'], ['Write the fix', 'agent', 'Claude Code on the server'], ['Check the code', 'check', 'tests, format, a judge'], ['Ask before the pull request', 'human'], ['Open the pull request', 'tool', 'an outside action'], ['Report', 'auto']],
      { done: 4, now: 'Failed at "Check the code" · 09:41', hist: 'ggrgggarggrgggrarrrr', ok: '71%', cost: '$0.92', runsToday: 3, runsAll: 41, budget: [38.20, 60], version: 9, updated: 'today at 09:12', suite: [9, 12],
        desc: 'Takes an issue with the label "agent:fix", writes a fix with a coding agent, checks it, and opens a pull request after a person says yes.',
        alert: 'It dropped from level 2 to level 1 by itself at 09:41, after three runs in a row stopped at "Check the code".',
        error: { step: 'Check the code', text: '2 tests failed in test/mishka_cms_core/pages_test.exs', code: '1) test update/2 keeps the slug when the title is unchanged\n   Assertion with == failed\n   left:  "why-we-built-it-2"\n   right: "why-we-built-it"\n2) test list/1 returns drafts last\n   ** (MatchError) no match of right hand side value: []' } }),
    wf('publish-post', 'Publish a post from a URL', 'Content', 'lena', 2, 'wait', { kind: 'chat', text: 'Starts from a chat message', detail: 'A link sent to the Newsroom team in Telegram or Slack', conn: 'Telegram, Slack' },
      [['A URL arrives', 'auto'], ['Fetch the page', 'tool'], ['Research and outline', 'ai'], ['Write the draft', 'ai'], ['Check the draft', 'check', 'links, grammar, a judge'], ['Approve the post', 'human'], ['Publish on the blog', 'tool', 'an outside action'], ['Share to the channel', 'tool', 'an outside action'], ['Save what was learned', 'auto']],
      { done: 5, now: 'Waiting for you at "Approve the post"', hist: 'gggggagggggggggaggga', ok: '96%', cost: '$0.19', runsToday: 6, runsAll: 112, budget: [14.60, 40], version: 14, updated: '2 days ago', suite: [12, 12],
        desc: 'Someone sends a link to the Newsroom. The team drafts a post from it, checks it, and publishes after an editor approves.' }),
    wf('refund-helper', 'Refund helper', 'Commerce', 'sara', 2, 'wait', { kind: 'webhook', text: 'Starts on a support ticket', detail: 'A webhook from the help desk when a ticket asks for money back', conn: 'Help desk' },
      [['Read the ticket', 'auto'], ['Find the order', 'tool'], ['Decide', 'ai'], ['Ask about a refund above the limit', 'human'], ['Refund', 'tool', 'a risky action'], ['Answer the customer', 'ai']],
      { done: 3, now: 'Waiting for you: refund above the limit', hist: 'ggggggggaggggggggggg', ok: '99%', cost: '$0.04', runsToday: 9, runsAll: 88, budget: [3.90, 15], version: 6, updated: 'last week', suite: [8, 8],
        desc: 'Reads a ticket that asks for money back, finds the order and refunds it. Above $100 a person decides.' }),
    wf('comment-moderation', 'Comment moderation', 'Content', 'lena', 3, 'run', { kind: 'event', text: 'On every Blog comment', detail: 'CMS event: a comment is created in Blog', conn: '' },
      [['Read the comment', 'auto'], ['Check it against the rules', 'ai'], ['Decide', 'branch'], ['Publish or hold', 'tool']],
      { done: 2, now: '310 runs today', hist: 'gggggggggggggggggggg', ok: '99.6%', cost: '$0.004', runsToday: 310, runsAll: 9300, budget: [1.24, 10], version: 21, updated: '3 weeks ago', suite: [14, 14], loop: { cycle: 12, durs: [1, 4, 1, 2], off: 0 },
        desc: 'Every new comment is read and checked against the rules of the site. A clean one is published, a doubtful one is held for an editor.' }),
    wf('nightly-cve', 'Nightly CVE check', 'Engineering', 'oscar', 3, 'run', { kind: 'schedule', text: 'Every night at 02:00', detail: 'Cron 0 2 * * * in Europe/Berlin. This run was started by hand by Oscar Ribeiro.', conn: '' },
      [['List the dependencies', 'auto'], ['Fetch the advisories', 'tool'], ['Match advisories', 'ai'], ['Open issues', 'tool', 'an outside action'], ['Report', 'auto']],
      { done: 2, now: 'Matching advisories', hist: 'ggggggggggnggggggggg', ok: '100%', cost: '$0.02', runsToday: 1, runsAll: 30, budget: [0.60, 5], version: 4, updated: 'last month', suite: [6, 6],
        desc: 'Every night it lists the dependencies of each repository, fetches new advisories and opens an issue for each match.' }),
    wf('order-confirmation', 'Order confirmation', 'Commerce', 'sara', 4, 'ok', { kind: 'event', text: 'On every paid order', detail: 'CMS event: an order is paid in the shop', conn: '' },
      [['Read the order', 'auto'], ['Render the email', 'auto'], ['Send it', 'tool'], ['Record it', 'auto']],
      { done: 4, now: 'Finished 12 s ago', hist: 'gggggggggggggggggggg', ok: '100%', cost: '$0.00', runsToday: 1204, runsAll: 31000, budget: [0, 0], version: 3, updated: '2 months ago', suite: null, loop: { cycle: 10, durs: [1, 1, 2, 1], off: 4 },
        desc: 'Sends the confirmation email for a paid order and records it. Plain automation, no AI step.' }),
    wf('share-post', 'Share a published post', 'Content', 'lena', 3, 'ok', { kind: 'event', text: 'When a post is published', detail: 'CMS event: a Blog post is published', conn: 'Telegram, Slack' },
      [['Read the post', 'auto'], ['Write the teaser', 'ai'], ['Check the tone', 'check'], ['Pick the image', 'auto'], ['Post to the channels', 'tool', 'an outside action'], ['Report', 'auto']],
      { done: 6, now: 'Finished a moment ago', hist: 'ggggggggggggaggggggg', ok: '99%', cost: '$0.03', runsToday: 18, runsAll: 640, budget: [2.10, 10], version: 8, updated: 'last week', suite: [9, 9], loop: { cycle: 48, durs: [3, 12, 6, 5, 8, 4], off: 9 },
        desc: 'When a post goes live, it writes a short teaser, checks the tone and posts it to the channels of the site.' }),
    wf('weekly-audit', 'Weekly site audit', 'Marketing', 'jonas', 2, 'pause', { kind: 'schedule', text: 'Every Monday at 07:00', detail: 'Cron 0 7 * * 1 in Europe/Berlin', conn: '' },
      [['Crawl the site', 'tool'], ['Check the links', 'auto'], ['Check the titles', 'ai'], ['Check the images', 'auto'], ['Write the report', 'ai'], ['Ask before sending', 'human'], ['Send the report', 'tool']],
      { done: 0, now: 'Paused by Jonas Weber on 3 Nov', hist: 'ggggggnnnnnnnnnnnnnn', ok: '98%', cost: '$0.31', runsToday: 0, runsAll: 24, budget: [1.86, 10], version: 5, updated: '3 Nov', suite: [7, 7],
        desc: 'Crawls the site every Monday, checks links, titles and images, and sends a report after a person looks at it.', pausedBy: 'Jonas Weber', pausedWhy: 'The site is being redesigned. Turn it on again after the launch.' }),
    wf('translate-docs', 'Translate new docs pages', 'Content', 'mina', 1, 'draft', { kind: 'event', text: 'When a docs page is published', detail: 'CMS event: a Documents page is published', conn: '' },
      [['Read the page', 'auto'], ['Translate it', 'ai'], ['Check the terms', 'check'], ['Ask which tag fits', 'human'], ['Save as a draft', 'tool']],
      { done: 0, now: 'Never published', hist: 'nnnnnnnnnnnnnnnnnnnn', ok: 'n/a', cost: 'n/a', runsToday: 0, runsAll: 0, budget: [0, 0], version: 0, updated: 'yesterday', suite: [0, 5],
        desc: 'Translates a new docs page into the other languages of the site and saves each as a draft.',
        todo: [['Give it a monthly budget', false], ['Run its 5 eval cases once', false], ['Try it once in the sandbox', false], ['Every AI step has a check', true], ['Someone answers its cards', true]] }),
    wf('stock-sync', 'Stock sync', 'Commerce', 'sara', 3, 'fail', { kind: 'schedule', text: 'Every 15 minutes', detail: 'Cron */15 * * * *', conn: 'Warehouse API' },
      [['Fetch the warehouse stock', 'tool'], ['Compare with the shop', 'auto'], ['Update the products', 'tool'], ['Flag low stock', 'auto'], ['Report', 'auto']],
      { done: 0, now: 'Failed at "Fetch the warehouse stock" · 13:45', hist: 'gggggggggggggggrrrrr', ok: '75%', cost: '$0.00', runsToday: 57, runsAll: 4100, budget: [0, 0], version: 12, updated: 'last month', suite: null,
        desc: 'Keeps the stock of the shop in step with the warehouse.',
        alert: 'The connection "Warehouse API" answers 401 since 12:45. Its token ended. Five runs failed, and the next one is skipped until the connection works.',
        error: { step: 'Fetch the warehouse stock', text: 'The warehouse answered 401: the token has ended', code: 'GET https://api.warehouse.example/v2/stock\n401 Unauthorized\n{"error":"token_expired","expired_at":"2026-11-12T12:44:58Z"}' } }),
    wf('changelog-writer', 'Changelog writer', 'Engineering', 'oscar', 2, 'fail', { kind: 'signal', text: 'When a release is tagged', detail: 'A tag that starts with "v" in a repository of mishka-group', conn: 'GitHub' },
      [['Read the commits', 'tool'], ['Group them', 'ai'], ['Write the entry', 'ai'], ['Check the entry', 'check'], ['Ask before the commit', 'human'], ['Commit the changelog', 'tool', 'an outside action']],
      { done: 2, now: 'Failed at "Write the entry" · 11:20', hist: 'gggggggggggggagggrgr', ok: '90%', cost: '$0.06', runsToday: 2, runsAll: 37, budget: [1.10, 8], version: 7, updated: '4 days ago', suite: [7, 8],
        desc: 'Writes the changelog entry of a release from its commits.',
        error: { step: 'Write the entry', text: 'The model answered with an empty text, twice', code: 'attempt 1: finish_reason=length, 0 characters\nattempt 2: finish_reason=length, 0 characters\nstopped: the output schema needs "entry"' } }),
    wf('daily-digest', 'Daily digest', 'Operations', 'alex', 4, 'run', { kind: 'schedule', text: 'Every day at 07:30', detail: 'Cron 30 7 * * * in Europe/Berlin', conn: 'Slack' },
      [['Collect yesterday', 'auto'], ['Write the digest', 'ai'], ['Check the numbers', 'check'], ['Send it', 'tool'], ['Report', 'auto']],
      { done: 1, now: 'Writing the digest', hist: 'gggggggggggggggggggg', ok: '100%', cost: '$0.05', runsToday: 1, runsAll: 212, budget: [1.50, 6], version: 5, updated: 'last month', suite: [5, 5],
        desc: 'Every morning it writes what ran, what it cost and what waits, and sends it to the owner.' }),
    wf('welcome-email', 'Welcome email', 'Marketing', 'jonas', 4, 'ok', { kind: 'event', text: 'When a person signs up', detail: 'CMS event: a user is created', conn: '' },
      [['Read the person', 'auto'], ['Pick the language', 'auto'], ['Send the email', 'tool'], ['Record it', 'auto']],
      { done: 4, now: 'Finished 3 min ago', hist: 'gggggggggggggggggggg', ok: '100%', cost: '$0.00', runsToday: 41, runsAll: 5200, budget: [0, 0], version: 2, updated: '3 months ago', suite: null,
        desc: 'Sends the welcome email in the language of the new person.' })
  ];
  var VERB = ['Tag', 'Summarize', 'Translate', 'Check', 'Sync', 'Archive', 'Report', 'Clean up', 'Answer', 'Draft', 'Review', 'Index', 'Schedule', 'Route', 'Notify about'];
  var THING = ['new products', 'support tickets', 'old drafts', 'broken links', 'abandoned carts', 'release notes', 'media files', 'docs pages', 'newsletter signups', 'price changes', 'failed payments', 'comments', 'redirects', 'search terms', 'invoices', 'reviews'];
  var TRIG = [['event', 'On a CMS event'], ['schedule', 'Every day at 06:00'], ['webhook', 'On a webhook'], ['chat', 'From a chat message'], ['schedule', 'Every hour'], ['manual', 'Started by hand']];
  // The other 1,027 workflows of the site are made the same way every time. Their states, levels and projects
  // add up, with the 13 named ones, to the numbers every page shows: 1,040 in all, 902 healthy, 37 running,
  // 5 waiting, 9 failing, 14 paused, 73 drafts; levels 212, 541, 239, 48; projects 312, 248, 164, 131, 118, 67.
  var GN = 1027;
  D.gen = function (i) {
    i = ((i % GN) + GN) % GN;
    var sp = (i * 211) % GN; var lq = (i * 389 + 5) % GN; var pq = (i * 433 + 3) % GN;
    var st = sp < 899 ? 'ok' : (sp < 933 ? 'run' : (sp < 936 ? 'wait' : (sp < 942 ? 'fail' : (sp < 955 ? 'pause' : 'draft'))));
    var lv = lq < 210 ? 1 : (lq < 747 ? 2 : (lq < 982 ? 3 : 4));
    var p = pq < 308 ? 'Content' : (pq < 553 ? 'Commerce' : (pq < 717 ? 'Support' : (pq < 845 ? 'Engineering' : (pq < 961 ? 'Marketing' : 'Operations'))));
    var oq = (i * 577 + 7) % GN; var o = D.person(oq < 184 ? 'lena' : (oq < 474 ? 'oscar' : (oq < 591 ? 'sara' : (oq < 630 ? 'mina' : (oq < 708 ? 'jonas' : (oq < 720 ? 'alex' : (oq < 867 ? 'tara' : (oq < 974 ? 'ben' : 'yuki'))))))));
    var t = TRIG[i % 6]; var n = st === 'wait' ? 6 + i % 3 : 3 + (i * 7) % 6;
    var steps = []; for (var s = 0; s < n; s++) { steps.push({ name: ['Read the input', 'Look it up', 'Decide', 'Write the result', 'Check it', 'Ask a person', 'Save it', 'Report'][s], kind: ['auto', 'tool', 'ai', 'ai', 'check', 'human', 'tool', 'auto'][s], note: '' }); }
    var done = st === 'ok' ? n : (st === 'run' ? 1 + i % (n - 1) : (st === 'fail' ? i % n : (st === 'wait' ? 5 : 0)));
    return { id: 'gen-' + i, name: VERB[i % 15] + ' ' + THING[(i * 5 + 3) % 16], project: p, owner: o.id, level: lv, state: st, trig: { kind: t[0], text: t[1], detail: t[1], conn: '' }, steps: steps, done: done,
      now: st === 'ok' ? 'Finished ' + (2 + i % 50) + ' min ago' : (st === 'run' ? 'Running "' + steps[done].name + '"' : (st === 'fail' ? 'Failed at "' + steps[done].name + '"' : (st === 'wait' ? 'Waiting for a person at "Ask a person"' : (st === 'pause' ? 'Paused by ' + o.name : 'Never published')))),
      hist: st === 'fail' ? 'gggggggggggggggggrgr' : (st === 'draft' ? 'nnnnnnnnnnnnnnnnnnnn' : (st === 'wait' ? 'ggggggggggagggggggga' : 'gggggggggggggggggggg')), ok: st === 'draft' ? 'n/a' : (st === 'fail' ? '9' + (i % 7) + '%' : '100%'), cost: st === 'draft' ? 'n/a' : '$0.0' + (i % 9),
      runsToday: st === 'draft' || st === 'pause' ? 0 : 2 + (i * 7) % 60, runsAll: st === 'draft' ? 0 : 40 + (i * 37) % 900, budget: [1 + (i % 7) * 0.4, 10], version: st === 'draft' ? 0 : 1 + i % 12, updated: (1 + i % 27) + ' days ago', suite: [5, 5],
      desc: 'A workflow of the ' + p + ' project.' };
  };
  // The other two sites of the install. A master who looks at all sites sees their workflows too: 318 on the shop and 54 on the docs.
  // Their states and levels are counted like those of this site, so every total of the master view adds up to 1,412.
  D.others = [{ id: 'x-ines', name: 'Ines Costa', role: 'Shop manager', project: 'Commerce', site: 'shop.mishka.tools' }, { id: 'x-marek', name: 'Marek Nowak', role: 'Developer', project: 'Commerce', site: 'shop.mishka.tools' }, { id: 'x-hana', name: 'Hana Sato', role: 'Docs lead', project: 'Content', site: 'docs.mishka.tools' }]
    .map(function (p) { return Object.assign({ may: ['Publisher in ' + p.project], made: ['nothing yet'], runs: 0, spend: [0, 10], answered: 0, waiting: 0, seen: 'today', maker: true, approver: false, agent: '' }, p); });
  D.OTHER = [['shop', 'shop.mishka.tools', 318, 'Commerce', { run: 11, fail: 3, pause: 4, draft: 21 }, [64, 166, 73, 15], ['x-ines', 'x-marek']], ['docs', 'docs.mishka.tools', 54, 'Content', { run: 2, fail: 0, pause: 1, draft: 6 }, [12, 28, 12, 2], ['x-hana']]];
  D.genOther = function () {
    if (D._oth) { return D._oth; }
    var pool = {}; D.genAll().forEach(function (w, i) { (pool[w.state] = pool[w.state] || []).push(i); }); var used = {}; D._oth = [];
    D.OTHER.forEach(function (o) { var n = o[2]; var c = o[4]; var a = c.run; var b = a + c.fail; var d = b + c.pause; var e = d + c.draft; var lv = o[5];
      for (var j = 0; j < n; j++) { var sp = (j * 211) % n; var lq = (j * 389 + 5) % n;
        var st = sp < a ? 'run' : (sp < b ? 'fail' : (sp < d ? 'pause' : (sp < e ? 'draft' : 'ok')));
        var k = used[st] = (used[st] === undefined ? 0 : used[st] + 1); var base = D.gen(pool[st][(k * 7 + 3) % pool[st].length]); var own = D.person(o[6][j % o[6].length]);
        var w = {}; Object.keys(base).forEach(function (key) { w[key] = base[key]; });
        w.id = o[0] + '-' + j; w.site = o[1]; w.project = o[3]; w.owner = own.id; w.level = lq < lv[0] ? 1 : (lq < lv[0] + lv[1] ? 2 : (lq < lv[0] + lv[1] + lv[2] ? 3 : 4)); w.desc = 'A workflow of ' + o[1] + '.';
        if (st === 'pause') { w.now = 'Paused by ' + own.name; }
        D._oth.push(w); } });
    return D._oth; };
  D.genAll = function () { if (!D._gens) { D._gens = []; for (var gi = 0; gi < GN; gi++) { D._gens.push(D.gen(gi)); } } return D._gens; };
  // What a person made is counted, so People, one person and the Workflows filter "Owner" agree.
  D.wfCountOf = function (id) { if (!D._wfc) { D._wfc = {}; D.workflows.concat(D.genAll()).forEach(function (w) { D._wfc[w.owner] = (D._wfc[w.owner] || 0) + 1; }); } return D._wfc[id] || 0; };
  D.people.forEach(function (pp) { var c = D.wfCountOf(pp.id); if (c && pp.made && / workflows?$/.test(pp.made[0] || '')) { pp.made[0] = c + (c === 1 ? ' workflow' : ' workflows'); } });
  D.wf = function (id) {
    var hit = D.workflows.filter(function (w) { return w.id === id; })[0];
    if (hit) { return hit; }
    if (String(id).indexOf('gen-') === 0) { return D.gen(parseInt(String(id).slice(4), 10)); }
    if (/^(shop|docs)-\d+$/.test(String(id))) { var oh = D.genOther().filter(function (w) { return w.id === id; })[0]; if (oh) { return oh; } }
    return D.workflows[0];
  };
  D.cards = [
    { id: 'c1', kind: 'Approve', title: 'Approve the post "Why we built a multi-site CMS"', wf: 'publish-post', run: 48214, by: 'Editor bot', who: ['lena', 'jonas', 'mina'], left: 3240, risk: 'It will be public on mishka.tools/blog.', step: 'Approve the post' },
    { id: 'c2', kind: 'Approve', title: 'Let the coding agent open a pull request', wf: 'fix-an-issue', task: 't338', run: 48171, by: 'Claude Code on the server', who: ['oscar', 'lena'], left: 10800, risk: 'It opens a pull request on mishka-group/mishka_cms_core. Level 1 asks every time.', step: 'Ask before the pull request' },
    { id: 'c3', kind: 'Approve', title: 'Refund above the limit: order 20418', wf: 'refund-helper', run: 48190, by: 'Refund helper', who: ['sara'], left: 18000, risk: 'A refund of $240.00. The limit of the workflow is $100.00.', step: 'Ask about a refund above the limit' },
    { id: 'c4', kind: 'Choose', title: 'Which tag fits this post?', wf: '', run: 0, by: 'Docs translator', who: ['mina', 'lena'], left: 32400, risk: 'The bot is unsure between three tags.', step: '' },
    { id: 'c5', kind: 'Approve', title: 'Post the weekly summary to Slack #general', wf: '', run: 0, by: 'Digest writer', who: ['alex'], left: 79200, risk: 'The first post of this bot in this channel.', step: '' },
    { id: 'c6', kind: 'Approve', title: 'Use this teaser for "Release notes 0.0.5"?', wf: 'share-post', run: 48242, by: 'Share a published post', who: ['lena'], left: 7200, risk: 'The tone check was unsure (0.62). Level 3 asks only when unsure.', step: 'Check the tone', at: 70 },
    { id: 'c7', kind: 'Approve', title: 'Let the coding agent open a draft pull request', wf: 'fix-an-issue', task: 't212', run: 48212, by: 'Claude Code on the server', who: ['alex'], left: 14400, risk: 'It pushes the branch auto/run-4190-feed-drafts and opens a draft pull request on mishka-group/mishka_blog.', step: '', at: 68 }
  ];
  var loopAt = function (L, T) {
    var x = T + (L.off || 0); var t = x % L.cycle; var n = Math.floor(x / L.cycle); var acc = 0; var step = L.durs.length; var prog = 1; var total = 0; var i;
    for (i = 0; i < L.durs.length; i++) { total += L.durs[i]; }
    for (i = 0; i < L.durs.length; i++) { if (t < acc + L.durs[i]) { step = i; prog = (t - acc) / L.durs[i]; break; } acc += L.durs[i]; }
    return { n: n, step: step, prog: prog, running: step < L.durs.length, elapsed: Math.min(t, total), idle: Math.max(0, t - total), total: total, t: t };
  };
  D.sim = function (T, S) {
    var ans = Object.assign({}, S.answered || {}); var held = S.wf || {}; var given = S.given || {};
    Object.keys(given).forEach(function (id) { var g = given[id]; var gc = D.cards.filter(function (c) { return c.id === id; })[0];
      if (g && gc && !ans[id] && T - g.at >= 45) { ans[id] = { how: gc.kind === 'Choose' ? 'choose' : 'approve', at: g.at + 45, by: g.to }; } });
    // A coding job answered on its own page counts as its card answered, and the other way round (see D.taskLive).
    D.cards.forEach(function (c) { var ta = c.task && (S.tasks || {})[c.task]; if (ta && !ans[c.id]) { ans[c.id] = { how: ta.how === 'approve' ? 'approve' : 'reject', at: ta.at, by: 'you', note: ta.why || '' }; } });
    var cards = D.cards.filter(function (c) { return !ans[c.id] && (!c.at || T >= c.at); }).map(function (c) { var o = {}; Object.keys(c).forEach(function (k) { o[k] = c[k]; }); o.leftNow = Math.max(0, c.left - T); return o; });
    var loops = {};
    D.workflows.forEach(function (w) { if (w.loop) { loops[w.id] = loopAt(w.loop, T); } });
    var cveStep = Math.min(4, 2 + Math.floor(T / 70)); var cveProg = cveStep >= 4 ? 1 : (T % 70) / 70;
    var digStep = Math.min(4, 1 + Math.floor(T / 45)); var digProg = (T % 45) / 45;
    var out = { T: T, cards: cards, waiting: cards.length, answered: ans, given: given, held: held, loops: loops, started: S.started || null, todo: S.todo || {},
      running: 37, runsToday: 4312 + Math.floor(T / 3), failedToday: 12, spend: 412.60 + T * 0.003, asked: 41 + (T >= 70 ? 1 : 0),
      cve: { step: cveStep, prog: cveProg, pct: Math.min(99, Math.round((cveStep - 2 + cveProg) * 45 + 8)) }, digest: { step: digStep, prog: digProg },
      newCard: T >= 70 && T < 76 && !ans.c6 };
    // How many workflows are in each state and at each level right now, counted over all of them, so every page agrees.
    var gone = S.archived || {}; var cnt = { ok: 0, run: 0, wait: 0, fail: 0, pause: 0, draft: 0 }; var lvc = [0, 0, 0, 0];
    var stOf = function (w) { var h = held[w.id]; return h === 'pause' ? 'pause' : (h === 'on' && (w.state === 'pause' || w.state === 'draft') ? 'ok' : w.state); };
    // A raise that was approved on Trust and budgets moves the workflow to its new level on every page.
    var qr = S.qRaise || {}; D.RAISES.forEach(function (r) { var rw = D.wf(r[1]); if (rw.level0 === undefined) { rw.level0 = rw.level; } var rd = qr[r[0]]; rw.level = rd && rd.how === 'yes' ? r[3] : rw.level0; });
    D.genAll().forEach(function (w) { if (gone[w.id]) { return; } cnt[stOf(w)]++; lvc[w.level - 1]++; });
    // A master on "All sites" counts the other two sites too.
    var allSites = S.site === 'all'; if (allSites) { D.genOther().forEach(function (w) { if (gone[w.id]) { return; } cnt[stOf(w)]++; lvc[w.level - 1]++; }); out.runsToday += 1543; out.failedToday += 4; }
    out.sites = allSites ? 3 : 1; out.spendX = allSites ? 147.5 : 0; out.cap = allSites ? 815 : 600;
    (S.made || []).forEach(function (m) { if (gone[m.id]) { return; } cnt[held[m.id] === 'on' ? 'ok' : (held[m.id] === 'pause' ? 'pause' : 'draft')]++; lvc[(m.level || 1) - 1]++; });
    D.workflows.forEach(function (w) { if (gone[w.id]) { return; } cnt[D.live(w, out).state]++; lvc[w.level - 1]++; });
    out.counts = cnt; out.levels = lvc; out.total = cnt.ok + cnt.run + cnt.wait + cnt.fail + cnt.pause + cnt.draft; out.running = cnt.run;
    return out;
  };
  // What a workflow looks like right now: its state, how many steps are done, and one line of text.
  var agoS = function (sec) { sec = Math.round(sec); return sec < 90 ? sec + ' s ago' : (sec < 5400 ? Math.round(sec / 60) + ' min ago' : Math.round(sec / 3600) + ' h ago'); };
  D.live = function (w, sim) {
    var st = w.state; var done = w.done; var now = w.now; var prog = 0; var runNo = 0; var moving = false;
    var ov = sim.held[w.id];
    if (ov === 'pause') { return { state: 'pause', done: 0, now: 'Paused by you just now', prog: 0, moving: false, runNo: 0 }; }
    if (ov === 'on' && (st === 'pause' || st === 'draft')) { return { state: 'ok', done: w.steps.length, now: st === 'draft' ? 'Published just now. It waits for its first run.' : 'On again. It waits for its next run.', prog: 0, moving: false, runNo: 0 }; }
    if (w.loop) { var L = sim.loops[w.id]; runNo = L.n; if (L.running) { st = 'run'; done = L.step; prog = L.prog; moving = true; now = 'Running "' + w.steps[L.step].name + '"'; } else { st = w.id === 'comment-moderation' ? 'run' : 'ok'; done = w.steps.length; now = 'Finished ' + (L.idle < 2 ? 'just now' : agoS(L.idle)); } }
    if (w.id === 'nightly-cve') { done = sim.cve.step; prog = sim.cve.prog; moving = sim.cve.step < 4; now = sim.cve.step >= 4 ? 'Writing the report' : (sim.cve.step === 2 ? 'Matching advisories · ' + sim.cve.pct + '%' : 'Opening issues'); }
    if (w.id === 'daily-digest') { done = sim.digest.step; prog = sim.digest.prog; moving = true; now = 'Running "' + w.steps[Math.min(4, sim.digest.step)].name + '"'; }
    var c = D.cards.filter(function (x) { return x.wf === w.id && w.state === 'wait'; })[0];
    if (c && sim.answered[c.id]) { var a = sim.answered[c.id]; var since = sim.T - a.at;
      if (a.how !== 'approve') { st = 'ok'; done = w.done; now = (a.how === 'reject' ? 'Stopped: you rejected it ' : 'Sent back for changes ') + (since < 5 ? 'just now' : agoS(since)); }
      else { var rest = w.steps.length - w.done - 1; var k = Math.floor(since / 5); if (k >= rest) { st = 'ok'; done = w.steps.length; now = 'Finished ' + (since - rest * 5 < 4 ? 'just now' : agoS(since - rest * 5)); } else { st = 'run'; done = w.done + 1 + k; prog = (since % 5) / 5; moving = true; now = 'Running "' + w.steps[done].name + '"'; } } }
    return { state: st, done: done, now: now, prog: prog, moving: moving, runNo: runNo };
  };
  // Run numbers count up across the whole site, so every workflow has its own latest number. A run that waits has the number on its card.
  D.runNo = function (w, sim) { var base = { 'comment-moderation': 48300, 'order-confirmation': 49400, 'share-post': 48240, 'publish-post': 48214, 'fix-an-issue': 48177, 'refund-helper': 48190, 'nightly-cve': 48226, 'daily-digest': 48233, 'stock-sync': 48158, 'changelog-writer': 48143, 'weekly-audit': 47310, 'welcome-email': 48205 }[w.id];
    if (base === undefined) { var h = 0; for (var i = 0; i < w.id.length; i++) { h = (h * 31 + w.id.charCodeAt(i)) % 997; } base = 47000 + h; }
    var L = sim.loops[w.id]; return base + (L ? L.n : 0); };
  D.search = function (q) {
    var s = q.toLowerCase(); var out = [];
    D.workflows.forEach(function (w) { if (w.name.toLowerCase().indexOf(s) >= 0 || w.project.toLowerCase().indexOf(s) >= 0) { out.push({ kind: 'Workflow', name: w.name, sub: w.project + ' · level ' + w.level + ' · ' + D.STATE[w.state].label, file: 'Workflow', sel: { wf: w.id }, icon: 'flow' }); } });
    D.people.forEach(function (p) { if (p.name.toLowerCase().indexOf(s) >= 0) { out.push({ kind: 'Person', name: p.name, sub: p.role, file: 'Person', sel: { person: p.id }, icon: 'user' }); } });
    D.cards.forEach(function (c) { if (c.title.toLowerCase().indexOf(s) >= 0) { out.push({ kind: 'Decision', name: c.title, sub: 'asked by ' + c.by, file: 'Decisions', sel: { card: c.id }, icon: 'checkc' }); } });
    [['Runs', 'Runs', 'Every run of every workflow', 'play'], ['Templates', 'Templates', 'Start a workflow from a ready one', 'grid'], ['Bots', 'Bots', 'Teams of bots and their channels', 'bot'], ['Trust and budgets', 'Trust', 'Levels, limits and spend', 'shield'], ['Evals', 'Evals', 'Proof that every AI part still works', 'beaker'], ['MCP hub', 'Hub', 'One address for every agent', 'server'], ['Knowledge', 'Knowledge', 'What every run can read', 'book'], ['Settings', 'Settings', 'Models, connections, triggers, plugins', 'cog']].forEach(function (p) {
      if (p[0].toLowerCase().indexOf(s) >= 0) { out.push({ kind: 'Page', name: p[0], sub: p[2], file: p[1], sel: null, icon: p[3] }); } });
    if (/^#?\d{2,}/.test(q)) { out.unshift({ kind: 'Run', name: 'Run #' + q.replace('#', ''), sub: 'Open the record of this run', file: 'Run', sel: { run: q.replace('#', '') }, icon: 'play' }); }
    return out.slice(0, 7);
  };
  D.bell = function (sim) {
    var fmt = function (s) { return s < 3600 ? Math.ceil(s / 60) + ' min' : Math.floor(s / 3600) + ' h'; };
    var out = sim.cards.slice(0, 3).map(function (c) { return { t: c.title, n: 'A decision · asked by ' + c.by, time: fmt(c.leftNow) + ' left', dot: A, file: 'Decisions', sel: { card: c.id } }; });
    out.push({ t: 'Fix an issue dropped to level 1', n: 'Three runs in a row stopped at "Check the code"', time: '09:41', dot: R, file: 'Workflow', sel: { wf: 'fix-an-issue' } });
    out.push({ t: 'Stock sync cannot reach the warehouse', n: 'The connection answers 401 since 12:45', time: '12:45', dot: R, file: 'Workflow', sel: { wf: 'stock-sync' } });
    out.push({ t: 'Release crew is held', n: 'Its budget of $13 is reached', time: '11:02', dot: A, file: 'Team', sel: { team: 'release' } });
    return out;
  };
  /*%%MORE_DATA%%*/
  return D;
}
