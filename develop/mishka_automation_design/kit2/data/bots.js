  // Bots and people: teams, the 12 bots, their mail, the platforms they talk on, and what a person may do.
  (function () {
  D.BTONE = { l: ['#eeedfb', '#4f4bcc'], g: ['#e9f6ef', '#177a53'], b: ['#eef1fb', '#3d55b8'], a: ['#fbf0e3', '#8a5a00'], n: ['#f2f1ec', '#5c5a54'] };
  D.teams = [
    { id: 'newsroom', name: 'Newsroom', project: 'Content', job: 'From a link or an idea to a published post.', owner: 'lena', level: 2, spent: 14.60, cap: 40, mail: 5, wakes: 41, asked: 4, lead: 'editor', leadJob: 'takes the work, splits it, writes',
      sources: ['People in Telegram', 'Mentions in Slack', 'Signals from CI', 'Its morning plan'], members: ['editor', 'fact', 'seo', 'translator'],
      hands: [['fact', 'gets claims · gives findings'], ['seo', 'gets a draft · gives title and tags'], ['translator', 'gets a published post · gives a translation']], rooms: { telegram: ['Mishka news (channel)', '4 direct chats'], slack: ['#general', 'direct messages'], discord: ['#blog-drafts', '#support', 'the direct chat with the bot'] } },
    { id: 'support', name: 'Support desk', project: 'Support', job: 'Answer what the docs answer. Hand the rest to a person.', owner: 'sara', level: 1, spent: 5.20, cap: 20, mail: 9, wakes: 58, asked: 11, lead: 'triage', leadJob: 'reads every message first',
      sources: ['Slack #support', 'Tickets', 'Mentions'], members: ['triage', 'refund', 'answerer', 'tagger'],
      hands: [['refund', 'gets an order · gives a prepared refund'], ['answerer', 'gets a question · gives an answer with its page'], ['tagger', 'gets a ticket · gives its tags']], rooms: { telegram: ['Support chat (group)'], slack: ['#support'] } },
    { id: 'release', name: 'Release crew', project: 'Engineering', job: 'Watch CI, deploys and advisories. Fix the small things.', owner: 'oscar', level: 3, spent: 13.00, cap: 13, mail: 2, wakes: 37, asked: 1, lead: 'watcher', leadJob: 'watches every pipeline',
      holds: [{ id: 'budget', name: 'Budget reached', note: 'it spent $13.00 of $13.00: raise it, or keep it held', by: 'The rules', at: 'today 13:41' }, { id: 'pause', name: 'Paused by Oscar Ribeiro', note: 'today 13:40, until the CVE fix is merged', by: 'Oscar Ribeiro', at: 'today 13:40' }],
      sources: ['GitHub', 'Deploy webhooks', 'Its night schedule'], members: ['watcher', 'cve', 'auditor'],
      hands: [['cve', 'gets a lock file · gives what to bump'], ['auditor', 'gets the site · gives tasks']], rooms: { slack: ['#releases'], github: ['mishka_cms_core', 'mishka_gervaz', '4 more repositories'] } },
    { id: 'solo', name: 'On its own', project: 'Operations', job: 'A bot without a team. It reports straight to its owner.', owner: 'alex', level: 4, spent: 0.20, cap: 2, mail: 0, wakes: 1, asked: 0, solo: true, lead: 'digest', leadJob: 'works alone',
      sources: ['Its morning schedule'], members: ['digest'], hands: [], rooms: { slack: ['#general'] } }
  ];
  D.bots = [
    { id: 'editor', name: 'Editor bot', i: 'EB', tone: 'l', awake: true, team: 'newsroom', role: 'Lead', job: 'Turns links and ideas into drafts. Never publishes alone.', level: 2, holds: 2, spend: 9.10, share: 62, wakes: 14, asked: 3,
      words: 'I take what comes into the Newsroom mailbox and turn it into drafts for the Mishka blog. I give the checking, the title and the translation to my team. I never publish. I ask an editor.',
      model: 'Claude Sonnet 5.5', fallback: 'Claude Opus 5.5', persona: 'calm editor', tools: [['blog.create_post', 0], ['media.upload', 0], ['knowledge.search', 0], ['blog.publish_post', 1], ['telegram.send_message', 1]], skills: ['mishka-blog-style', 'humanizer'], memories: ['Site memory', 'Mishka Automation'], schedule: 'weekdays 09:40',
      last: [['Drafted "Why we built a multi-site CMS", asked an editor', '14:18', 'warn', 'mailbox', 'publish-post'], ['Answered a question about post scheduling', '13:02', 'ok', 'mention', ''], ['Morning plan: 2 drafts, 1 follow-up', '09:40', 'ok', 'schedule', ''], ['Stopped: a link could not be fetched', '09:12', 'bad', 'mailbox', 'publish-post']] },
    { id: 'fact', name: 'Fact checker', i: 'FC', tone: 'b', awake: true, team: 'newsroom', role: 'Member', job: 'Checks every claim against its source.', level: 2, holds: 1, spend: 2.40, share: 16, wakes: 11, asked: 0 },
    { id: 'seo', name: 'SEO helper', i: 'SH', tone: 'g', awake: false, team: 'newsroom', role: 'Member', job: 'Proposes a title, a summary and tags.', level: 3, holds: 0, spend: 0.90, share: 6, wakes: 7, asked: 1 },
    { id: 'translator', name: 'Docs translator', i: 'DT', tone: 'a', awake: true, team: 'newsroom', role: 'Member', job: 'Translates what is published.', level: 2, holds: 1, spend: 2.20, share: 16, wakes: 9, asked: 1, owner: 'mina' },
    { id: 'triage', name: 'Support triage', i: 'ST', tone: 'g', awake: true, team: 'support', role: 'Lead', job: 'Sorts each message: answer, refund, or a person.', level: 1, holds: 3, spend: 3.20, share: 62, wakes: 31, asked: 6,
      words: 'I read every message that reaches the Support desk first. What the docs answer goes to Docs answerer, a refund goes to Refund helper, and anything else goes to a person with what I know so far.',
      model: 'Claude Haiku 5.5', fallback: 'Claude Sonnet 5.5', persona: 'short and kind', tools: [['helpdesk.read_ticket', 0], ['knowledge.search', 0], ['helpdesk.reply', 1], ['slack.send_message', 1]], skills: ['support-tone', 'refund-policy'], memories: ['Site memory', 'Support project notes'], schedule: 'every day 08:00',
      last: [['Sorted ticket 5521: not in the docs, asked a person', '13:48', 'warn', 'signal', ''], ['Handed order 20418 to Refund helper', '14:20', 'ok', 'mailbox', 'refund-helper'], ['Listed 3 tickets older than 2 days', '08:00', 'ok', 'schedule', '']] },
    { id: 'refund', name: 'Refund helper', i: 'RH', tone: 'a', awake: true, team: 'support', role: 'Member', job: 'Prepares a refund. A person approves above the limit.', level: 2, holds: 1, spend: 1.10, share: 21, wakes: 9, asked: 4 },
    { id: 'answerer', name: 'Docs answerer', i: 'DA', tone: 'b', awake: true, team: 'support', role: 'Member', job: 'Answers from the published docs, with the link.', level: 1, holds: 2, spend: 0.70, share: 13, wakes: 14, asked: 1, owner: 'tara' },
    { id: 'tagger', name: 'Ticket tagger', i: 'TT', tone: 'n', awake: true, team: 'support', role: 'Member', job: 'Tags each ticket by product and urgency.', level: 1, holds: 0, spend: 0.20, share: 4, wakes: 4, asked: 0, owner: 'tara' },
    { id: 'watcher', name: 'Release watcher', i: 'RW', tone: 'b', awake: false, team: 'release', role: 'Lead', job: 'Watches CI and deploys, pushes small fixes on its own branch.', level: 3, holds: 1, spend: 9.80, share: 76, wakes: 22, asked: 1,
      words: 'I watch every pipeline and every deploy of the Mishka repositories. A small, clear break I fix on my own branch and open a pull request. Anything bigger goes to Oscar Ribeiro with what I found.',
      model: 'Claude Sonnet 5.5', fallback: 'Claude Opus 5.5', persona: 'exact, no small talk', tools: [['github.read_checks', 0], ['repo.search', 0], ['repo.write_branch', 0], ['github.open_pull_request', 1], ['slack.send_message', 1]], skills: ['read-a-stack-trace', 'write-a-small-fix'], memories: ['Mishka Automation', 'Engineering project notes'], schedule: 'every night 01:30',
      last: [['Held: the budget of the team is reached', '13:41', 'warn', 'mailbox', ''], ['Bumped phoenix_live_view in mishka_gervaz, opened a pull request', '11:20', 'ok', 'signal', 'fix-an-issue'], ['Night watch: 2 pipelines, both green', '01:30', 'ok', 'schedule', '']] },
    { id: 'cve', name: 'CVE sentinel', i: 'CS', tone: 'n', awake: false, team: 'release', role: 'Member', job: 'Checks advisories against the lock files each night.', level: 3, holds: 0, spend: 1.30, share: 10, wakes: 8, asked: 0 },
    { id: 'auditor', name: 'Night auditor', i: 'NA', tone: 'l', awake: false, team: 'release', role: 'Member', job: 'Audits the site every night and opens tasks.', level: 2, holds: 0, spend: 1.90, share: 14, wakes: 7, asked: 0 },
    { id: 'digest', name: 'Digest writer', i: 'DW', tone: 'g', awake: true, team: 'solo', role: 'Alone', job: 'Writes the morning digest of runs, costs and open decisions.', level: 4, holds: 0, spend: 0.20, share: 100, wakes: 1, asked: 1,
      words: 'Every morning I write what ran yesterday, what it cost and what still waits, and I send it to Alex Brandt. I have no team and I ask before I post in a channel for the first time.',
      model: 'Claude Haiku 5.5', fallback: 'none', persona: 'plain numbers', tools: [['automation.read_runs', 0], ['automation.read_spend', 0], ['mail.send', 0], ['slack.send_message', 1]], skills: ['plain-numbers'], memories: ['Site memory'], schedule: 'every day 07:30',
      last: [['Asked before the first post in Slack #general', '07:32', 'warn', 'schedule', 'daily-digest'], ['Morning digest sent to Alex Brandt', '07:31', 'ok', 'schedule', 'daily-digest']] }
  ];
  D.team = function (id) { var k = String(id || '').toLowerCase(); return D.teams.filter(function (t) { return t.id === k || t.name.toLowerCase() === k; })[0] || D.teams[0]; };
  D.bot = function (id) {
    var k = String(id || '').toLowerCase(); var hit = D.bots.filter(function (b) { return b.id === k || b.name.toLowerCase() === k; })[0];
    if (hit) { return hit; }
    var name = String(id || 'A bot'); var parts = name.split(/[\s_-]+/);
    return { id: k, name: name.charAt(0).toUpperCase() + name.slice(1), i: (parts[0].charAt(0) + (parts[1] ? parts[1].charAt(0) : parts[0].charAt(1) || '')).toUpperCase(), tone: 'n', awake: false, team: 'solo', role: 'Alone', job: 'A bot that is not part of the sample teams.', level: 1, holds: 0, spend: 0, share: 0, wakes: 0, asked: 0, unknown: true };
  };
  D.botOwner = function (b) { return b.owner || D.team(b.team).owner; };
  D.botMore = function (b) {
    var t = D.team(b.team); var lead = b.role === 'Lead' || b.role === 'Alone';
    return { words: b.words || (b.job + ' I work only on what my lead hands me, and I give the result back to my lead.'), model: b.model || 'Claude Haiku 5.5', fallback: b.fallback || 'Claude Sonnet 5.5', persona: b.persona || 'short and exact',
      tools: b.tools || [['knowledge.search', 0], ['web.fetch', 0], ['blog.read_posts', 0]], skills: b.skills || ['brand-voice'], memories: b.memories || ['Site memory'], schedule: b.schedule || 'none',
      last: b.last || (b.unknown ? [] : [['Finished what the lead handed over', '14:17', 'ok', 'handoff', ''], ['Gave a finding back to the lead', '13:58', 'ok', 'handoff', ''], ['Slept: nothing in the mailbox for it', '12:00', 'mute', 'schedule', '']]),
      caps: b.caps || (lead ? [2, 40, 20] : [1, 30, 10]) };
  };
  // What holds a team right now, after what the viewer lifted or added in this session.
  D.holdsOf = function (t, S) {
    var x = (S.b_holds || {})[t.id] || {}; var out = (t.holds || []).filter(function (h) { return !x[h.id]; });
    if (x.mine) { out = out.concat([{ id: 'mine', name: 'Paused by you', note: x.mine === true ? 'just now' : 'just now: ' + x.mine, by: 'You', at: 'just now' }]); }
    return out;
  };
  D.teamCap = function (t, S) { var c = (S.b_cap || {})[t.id]; return c === undefined ? t.cap : c; };
  D.botState = function (b, S) {
    var t = D.team(b.team); var held = D.holdsOf(t, S).length > 0; var paused = !!(S.b_pause || {})[b.id];
    if (paused) { return { key: 'paused', label: 'Paused', bg: '#f2f1ec', fg: '#5c5a54', dot: '#a8a5a0' }; }
    if (held) { return { key: 'held', label: 'Held with its team', bg: '#fdf3dc', fg: '#8a5a00', dot: '#e0a23a' }; }
    return b.awake ? { key: 'awake', label: 'Awake', bg: '#edf7f1', fg: '#177a53', dot: '#1f9d6b' } : { key: 'asleep', label: 'Asleep', bg: '#f2f1ec', fg: '#5c5a54', dot: '#a8a5a0' };
  };
  // Teams and bots as they are now: the sample ones plus what the viewer made, moved or edited in this session.
  var copy = function (o) { var c = {}; Object.keys(o).forEach(function (k) { c[k] = o[k]; }); return c; };
  D.teamsAll = function (S) { var ed = S.b_tedit || {}; var gone = S.b_tgone || {};
    return D.teams.concat(S.b_teams || []).filter(function (t) { return !gone[t.id]; }).map(function (t) { if (!ed[t.id]) { return t; } var c = copy(t); Object.keys(ed[t.id]).forEach(function (k) { c[k] = ed[t.id][k]; }); return c; }); };
  D.teamAny = function (id, S) { var k = String(id || '').toLowerCase(); var all = D.teamsAll(S); return all.filter(function (t) { return t.id === k || t.name.toLowerCase() === k; })[0] || all[0]; };
  D.botsAll = function (S) { var mv = S.b_move || {}; var ed = S.b_edit || {}; var gone = S.b_gone || {};
    return D.bots.concat(S.b_bots || []).filter(function (b) { return !gone[b.id]; }).map(function (b) { if (!mv[b.id] && !ed[b.id]) { return b; } var c = copy(b);
      if (ed[b.id]) { Object.keys(ed[b.id]).forEach(function (k) { c[k] = ed[b.id][k]; }); }
      if (mv[b.id]) { c.team = mv[b.id]; c.role = mv[b.id] === 'solo' ? 'Alone' : 'Member'; c.holds = 0; }
      // leadOf: the team this bot was made the lead of ("" when another bot took the lead)
      if (ed[b.id] && ed[b.id].leadOf !== undefined) { c.role = c.team === 'solo' ? 'Alone' : (ed[b.id].leadOf === c.team ? 'Lead' : 'Member'); }
      return c; }); };
  D.botAny = function (id, S) { var k = String(id || '').toLowerCase(); return D.botsAll(S).filter(function (b) { return b.id === k || b.name.toLowerCase() === k; })[0] || D.bot(id); };
  D.membersOf = function (t, S) { var all = D.botsAll(S).filter(function (b) { return b.team === t.id; }); var rank = { Lead: 0, Alone: 0, Member: 1 }; return all.slice().sort(function (a, b) { return (rank[a.role] || 0) - (rank[b.role] || 0); }); };
  // Where a decision card comes from: its workflow, or the team of the bot that asked.
  D.cardFrom = function (c, S) { var w = c.wf ? D.wf(c.wf) : null; if (w) { return w.name; } var b = D.botsAll(S).filter(function (x) { return x.name === c.by; })[0]; if (!b) { return 'A bot'; } var t = D.teamAny(b.team, S); return t.solo ? 'A bot on its own' : t.name; };
  D.TEAMWF = { newsroom: 'publish-post', support: 'refund-helper', release: 'fix-an-issue', solo: 'daily-digest' };
  // The wakes of a team, newest first. A wake is one run of one bot, with the reason that woke it.
  D.wakesOf = function (t, S, T) {
    var rows = []; var no = 48200;
    D.membersOf(t, S).forEach(function (b) { D.botMore(b).last.forEach(function (l, i) { rows.push({ t: l[1], bot: b, text: l[0], tone: l[2], why: l[3], wf: l[4] || D.TEAMWF[t.id] || 'publish-post', cost: l[2] === 'mute' ? '$0.00' : '$0.' + ('0' + (2 + (b.name.length * 7 + i * 13) % (b.role === 'Member' ? 9 : 34))).slice(-2), no: 0 }); }); });
    rows.sort(function (a, b) { var k = function (x) { return /^\d\d:\d\d$/.test(x.t) ? x.t : '00:00'; }; return k(a) < k(b) ? 1 : (k(a) > k(b) ? -1 : 0); });
    rows.forEach(function (r, i) { r.no = no - i * 3 - t.name.length; });
    var held = D.holdsOf(t, S).length > 0;
    if (!held && !t.isNew && T >= 12) { var lead = D.membersOf(t, S)[0]; if (lead) { rows.unshift({ t: 'now', bot: lead, text: T >= 40 ? 'Sorted the mailbox: 1 new item' : 'Reading a new item in the mailbox', tone: T >= 40 ? 'ok' : 'run', why: 'mailbox', wf: D.TEAMWF[t.id] || 'publish-post', cost: T >= 40 ? '$0.03' : 'so far $0.01', no: no + 12 + t.name.length, live: T < 40 }); } }
    return rows;
  };
  // Mail. An item: [id, from, tag, kind, time, subject, where, holder bot id or '', state, unread, thread, link]
  // thread row: [who, time, text, kind ('bot' the holder, 'other' another bot, 'sys' the run or the rules, '' a person), tag]
  var M = function (id, from, tag, kind, t, subject, where, holder, state, unread, thread, link) { return { id: id, from: from, tag: tag, kind: kind, t: t, subject: subject, where: where, holder: holder, state: state, unread: unread, thread: thread, link: link || null }; };
  D.MAILKIND = { work: ['Work', '#f2f1fc', '#4f4bcc'], mention: ['Mention', '#f2f1ec', '#5c5a54'], handoff: ['Handoff', '#eef1fb', '#3d55b8'], answer: ['Answer', '#edf7f1', '#177a53'], signal: ['Signal', '#fbf0e3', '#8a5a00'], system: ['System', '#f2f1ec', '#5c5a54'], sent: ['Sent', '#f2f1ec', '#5c5a54'] };
  D.MAILSTATE = { 'new': ['New', '#f2f1fc', '#4f4bcc'], working: ['Working on it', '#f2f1fc', '#4f4bcc'], waiting: ['Waits for a person', '#fdf3dc', '#8a5a00'], later: ['Comes back later', '#f2f1ec', '#5c5a54'], done: ['Done', '#edf7f1', '#177a53'], draft: ['Reply ready, asks first', '#fdf3dc', '#8a5a00'], away: ['Sent to another team', '#f2f1ec', '#5c5a54'], failed: ['Not delivered', '#fbeef1', '#a23a52'] };
  D.MAILBOXES = [['inbox', 'Inbox', 'inbox'], ['working', 'Working on', 'pulse'], ['waiting', 'Waits for a person', 'user'], ['later', 'Comes back later', 'clock'], ['done', 'Done today', 'checkc'], ['sent', 'Sent', 'send']];
  var card = function (id) { return { file: 'Decisions', sel: { card: id }, text: 'Open the card' }; };
  var run = function (wf, text) { return { file: 'Run', sel: { wf: wf, run: 'latest' }, text: text || 'Open the run' }; };
  // An item has one state. The folders are views: Inbox holds every open item, Working on and Waits for a person
  // show the open items in that state, and an item that is put away, done or sent on leaves the inbox.
  D.mail = {
    newsroom: {
      open: [
        M('n1', 'Lena Fischer', '', 'work', '14:15', 'Draft a post from this link: one install, many sites', 'Telegram · direct chat · linked, an editor', 'editor', 'waiting', false, [['Lena Fischer', '14:15', 'https://example.com/multi-site please make a draft for the blog.'], ['Editor bot', '14:15', 'I am on it. I will research and write. Fact checker checks the claims, SEO helper proposes the title.', 'bot', 'EB'], ['Fact checker', '14:17', 'One link returns 404. Sent back to Editor bot.', 'other', 'FC'], ['The run', '14:18', 'Run #48,214: 5 of 9 steps done. The draft passed its checks after one fix round.', 'sys'], ['Editor bot', '14:18', 'I need an editor: approve the post before it is published. The card ends in 1 hour.', 'bot', 'EB']], card('c1')),
        M('n2', 'Jonas Weber', '', 'mention', '14:02', 'Can you check the title of yesterday’s post?', 'Slack · #general · a mention gives no work', 'seo', 'draft', true, [['Jonas Weber', '14:02', '@newsroom can you check the title of yesterday’s post?'], ['The rules', '14:02', 'A mention alone gives no work. The team may answer. It starts nothing.', 'sys'], ['SEO helper', '14:03', 'The title has 62 characters and repeats "CMS". A shorter one: "One install, many sites".', 'bot', 'SH'], ['The rules', '14:03', 'Posting in a channel asks first here. The reply waits for a person.', 'sys']]),
        M('n3', 'Fact checker', 'FC', 'handoff', '13:58', 'Two claims in draft 4183 have no source', 'Inside the team · depth 1 of 2', 'editor', 'new', true, [['Fact checker', '13:58', 'No source for "three times faster" and for "40% fewer queries". Back to you.', 'other', 'FC'], ['Editor bot', '13:58', 'Taken. I will source them or remove them in the next fix round.', 'bot', 'EB']], run('publish-post')),
        M('n4', 'Mina Park', '', 'answer', '13:40', 'Approved: translate the release notes', 'An answer to a question the lead asked at 13:12 · two pages of four are done', 'translator', 'working', false, [['Editor bot', '13:12', 'May Docs translator translate the release notes? It costs about $0.20.', 'other', 'EB'], ['Mina Park', '13:40', 'Yes, go ahead.'], ['Docs translator', '13:41', 'Started. Two pages of four are done.', 'bot', 'DT']]),
        M('n5', 'Link check', 'CI', 'signal', '13:31', 'Finished: 1 broken link on the blog', 'Webhook · the lead asked to be woken when the check ends', '', 'new', true, [['Link check', '13:31', '/docs/installer/hooks returns 404 in the post "Why we built a multi-site CMS".', 'sys'], ['The mailbox', '13:31', 'Nobody holds it yet. The lead takes it on its next wake.', 'sys']]),
        M('n10', 'Docs translator', 'DT', 'work', '05:10', 'Which tag fits this post?', 'A decision card · it is unsure between three tags', 'translator', 'waiting', false, [['Docs translator', '05:10', 'I translated the post. Three tags fit and I cannot tell which one the site uses for this topic.', 'bot', 'DT']], card('c4'))
      ],
      later: [
        M('n11', 'Editor bot', 'EB', 'system', 'tomorrow 09:40', 'Morning plan: drafts and follow-ups', 'The lead’s own schedule, every weekday', 'editor', 'later', false, [['Editor bot', '09:40', 'Every weekday I list the open drafts and follow-ups of the team, and tell Lena Fischer.', 'bot', 'EB']]),
        M('n12', 'Editor bot', 'EB', 'system', 'Fri 10:00', 'Ask again about the pricing post', 'A follow-up the lead set itself', 'editor', 'later', false, [['Editor bot', '10:02', 'Nobody answered about the pricing post. I will ask again on Friday.', 'bot', 'EB']])
      ],
      done: [
        M('n13', 'Jonas Weber', '', 'mention', '13:02', 'How do I schedule a post?', 'Slack · #general · answered from the docs', 'editor', 'done', false, [['Jonas Weber', '13:02', 'How do I schedule a post?'], ['Editor bot', '13:02', 'Open the post, choose "Publish later" and pick a date. The docs page is linked.', 'bot', 'EB']]),
        M('n14', 'Lena Fischer', '', 'work', '11:40', 'Draft: what is new in the installer', 'Telegram · draft 4179, approved as it was', 'editor', 'done', false, [['Lena Fischer', '11:02', 'A draft about the new installer hooks, please.'], ['Editor bot', '11:40', 'Draft 4179 is ready and was approved.', 'bot', 'EB']], run('publish-post')),
        M('n15', 'Mina Park', '', 'work', '10:15', 'Translate "Getting started" into German', 'Slack · direct message', 'translator', 'done', false, [['Docs translator', '10:15', 'Done. The German page is saved as a draft.', 'bot', 'DT']]),
        M('n16', 'Link check', 'CI', 'signal', '09:05', 'Finished: no broken link', 'Webhook', 'editor', 'done', false, [['Link check', '09:05', 'All 212 links open.', 'sys']])
      ],
      sent: [
        M('n17', 'To Lena Fischer', '', 'sent', '14:18', 'I need an editor: approve the post', 'A decision card, in the admin and in Telegram', 'editor', 'done', false, [['Editor bot', '14:18', 'I need an editor: approve the post before it is published.', 'bot', 'EB']], card('c1')),
        M('n18', 'To Support desk', 'SD', 'sent', '12:10', 'A reader asks for a refund in a blog comment', 'Sent to the right team', 'editor', 'away', false, [['Editor bot', '12:10', 'This is not our job. A reader asks for a refund under the pricing post. Over to Support desk.', 'bot', 'EB']]),
        M('n19', 'To Slack #general', 'S', 'sent', '13:02', 'How to schedule a post', 'A reply in the thread that asked', 'editor', 'done', false, [['Editor bot', '13:02', 'Open the post, choose "Publish later" and pick a date.', 'bot', 'EB']])
      ]
    },
    support: {
      open: [
        M('s1', 'Tom Becker', '', 'work', '14:20', 'Charged twice for order 20418', 'Slack · #support · a customer, not linked', 'refund', 'waiting', true, [['Tom Becker', '14:20', 'I was charged twice for order 20418.'], ['Support triage', '14:20', 'This is a refund. Over to Refund helper.', 'other', 'ST'], ['Refund helper', '14:21', 'Prepared: $240.00 back to the card. It is above the limit of $100.00, so I ask Sara Nilsson.', 'bot', 'RH']], card('c3')),
        M('s13', 'Ticket 5529', 'TK', 'signal', '14:12', 'The app stops when I upload a photo', 'Tickets · new', '', 'new', true, [['Ticket 5529', '14:12', 'The upload stops at 80% on a phone.', 'sys'], ['The mailbox', '14:12', 'Nobody holds it yet. The lead takes it on its next wake.', 'sys']]),
        M('s14', 'Ticket 5528', 'TK', 'signal', '14:06', 'Is there a discount for students?', 'Tickets · new', 'answerer', 'new', true, [['Ticket 5528', '14:06', 'Do you have a price for students?', 'sys'], ['Support triage', '14:06', 'The docs answer this. Over to Docs answerer.', 'other', 'ST']]),
        M('s15', 'A guest', '', 'mention', '13:55', 'Where is my parcel?', 'Telegram · Support chat · not linked', 'answerer', 'working', false, [['A guest', '13:55', 'Where is my parcel? Order 20402.'], ['Docs answerer', '13:55', 'I am looking up the tracking link.', 'bot', 'DA']]),
        M('s3', 'Ticket 5521', 'TK', 'signal', '13:48', 'Cannot sign in after the update', 'Tickets · not in the docs, the lead asks a person', 'triage', 'waiting', true, [['Ticket 5521', '13:48', 'A customer cannot sign in since this morning.', 'sys'], ['Support triage', '13:48', 'This is not in the docs. I wrote down what I know. Who should look at it?', 'bot', 'ST']]),
        M('s4', 'Ticket 5524', 'TK', 'signal', '13:40', 'Where is my invoice for October?', 'Tickets', 'answerer', 'working', false, [['Docs answerer', '13:41', 'The docs say where invoices are. I am writing the answer with the link.', 'bot', 'DA']]),
        M('s16', 'Ticket 5527', 'TK', 'signal', '13:36', 'Please change my email address', 'Tickets · new', 'triage', 'new', false, [['Support triage', '13:36', 'An account change. I check who may do it.', 'bot', 'ST']]),
        M('s6', 'Ticket 5519', 'TK', 'work', '13:10', 'Invoice with the wrong address', 'Tickets', 'triage', 'working', false, [['Support triage', '13:10', 'I am collecting the order and the address change.', 'bot', 'ST']]),
        M('s8', 'Ticket 5516', 'TK', 'signal', '12:31', 'Refund for a damaged parcel', 'Tickets', 'refund', 'working', false, [['Refund helper', '12:31', 'Order 20391, $38.00. It is under the limit. I prepare the refund and the answer.', 'bot', 'RH']], run('refund-helper'))
      ],
      later: [M('s11', 'Support triage', 'ST', 'system', 'tomorrow 08:00', 'Tickets older than 2 days', 'The lead’s own schedule', 'triage', 'later', false, [['Support triage', '08:00', 'Each morning I list the tickets that still wait.', 'bot', 'ST']])],
      done: [
        M('s2', 'Ines Duarte', '', 'mention', '14:05', 'How do I add a second site?', 'Slack · #support · answered from the docs', 'answerer', 'done', false, [['Ines Duarte', '14:05', 'How do I add a second site?'], ['Docs answerer', '14:05', 'Open Sites, press New site and add its domain. The docs page is linked.', 'bot', 'DA']]),
        M('s5', 'Paul Meyer', '', 'work', '13:23', 'Please tag the tickets of this morning', 'Slack · direct message · linked', 'tagger', 'done', false, [['Paul Meyer', '13:22', 'Please tag the tickets of this morning.'], ['Ticket tagger', '13:23', 'Tagged 14 tickets: 9 shop, 3 sign-in, 2 billing.', 'bot', 'TT']]),
        M('s7', 'A guest', '', 'mention', '12:58', 'Do you ship to Norway?', 'Telegram · Support chat · not linked', 'answerer', 'done', false, [['A guest', '12:58', 'Do you ship to Norway?'], ['Docs answerer', '12:58', 'Yes. The shipping page lists the countries and the cost. The link is below.', 'bot', 'DA']]),
        M('s9', 'Tara Singh', '', 'answer', '12:05', 'Yes, close the duplicates', 'An answer to a question of the lead', 'triage', 'done', false, [['Support triage', '11:50', 'Five tickets say the same thing. May I close four as duplicates?', 'bot', 'ST'], ['Tara Singh', '12:05', 'Yes, close the duplicates.']])
      ],
      sent: [M('s12', 'To Sara Nilsson', '', 'sent', '14:21', 'A refund needs you: order 20418', 'A decision card', 'refund', 'done', false, [['Refund helper', '14:21', 'A refund of $240.00 needs a person.', 'bot', 'RH']], card('c3'))]
    },
    release: {
      open: [
        M('r1', 'GitHub', 'GH', 'signal', '14:02', 'CI failed on mishka_gervaz, main', 'A webhook · it waits, the team is held', '', 'new', true, [['GitHub', '14:02', 'The test job failed on main.', 'sys'], ['The rules', '14:02', 'The team is held. The item waits and nothing starts.', 'sys']]),
        M('r2', 'Deploy webhook', 'DP', 'signal', '13:50', 'Deploy of mishka.tools finished', 'A webhook · it waits, the team is held', '', 'new', true, [['Deploy webhook', '13:50', 'The deploy finished. The check after a deploy has not run.', 'sys']]),
        M('r3', 'The rules', '··', 'system', '13:41', 'The budget is reached: raise it, or keep the team held', 'A hold on the team', 'watcher', 'waiting', false, [['The rules', '13:41', 'The team spent $13.00 of $13.00. It is held until someone who may raise budgets decides.', 'sys']])
      ],
      later: [M('r4', 'CVE sentinel', 'CS', 'system', 'tonight 02:00', 'Check advisories against the lock files', 'Its own schedule · skipped while held', 'cve', 'later', false, [['The rules', '', 'A schedule does not wake a held team.', 'sys']])],
      done: [M('r5', 'GitHub', 'GH', 'signal', '11:20', 'Bumped phoenix_live_view in mishka_gervaz', 'A pull request, merged by Oscar Ribeiro', 'watcher', 'done', false, [['Release watcher', '11:20', 'The pull request passed its checks and a person merged it.', 'bot', 'RW']], run('fix-an-issue'))],
      sent: [
        // The same three comments the GitHub channel page lists as not sent. A retry here or there clears both.
        Object.assign(M('r7', 'To GitHub · mishka_installer', 'GH', 'sent', '09:58', '3 comments on the issues of mishka_installer', 'Not delivered · GitHub answered 403', 'cve', 'failed', true, [['CVE sentinel', '09:58', 'Issue 77: the lock file needs a bump of plug to 1.16.2. Issues 78 and 81 get the same note.', 'bot', 'CS'], ['GitHub', '09:58', 'Refused with 403: the app has no access to this repository any more.', 'sys'], ['The mailbox', '09:59', 'Tried 3 times. The comments are kept and nothing is lost.', 'sys']]), { failKey: 'github', failText: 'GitHub answered 403 for mishka_installer: the app has no access to that repository any more. Give the GitHub app access again, then send it again.' }),
        M('r6', 'To Oscar Ribeiro', '', 'sent', '13:41', 'The budget is reached', 'A note in the admin and in Slack', 'watcher', 'done', false, [['The rules', '13:41', 'Raise the budget and resume, or keep the team held.', 'sys']])]
    },
    solo: {
      open: [M('d1', 'Digest writer', 'DW', 'work', '07:32', 'Post the weekly summary to Slack #general', 'A decision card · its first post in this channel', 'digest', 'waiting', false, [['Digest writer', '07:32', 'The weekly summary is ready. I have never posted in #general, so I ask first.', 'bot', 'DW']], card('c5'))],
      later: [M('d2', 'Digest writer', 'DW', 'system', 'tomorrow 07:30', 'Morning digest of runs, costs and open decisions', 'Its own schedule, every day', 'digest', 'later', false, [['Digest writer', '07:30', 'Every morning I write the digest and send it to Alex Brandt.', 'bot', 'DW']])],
      done: [M('d3', 'Digest writer', 'DW', 'system', '07:30', 'Morning digest sent', 'Its own schedule', 'digest', 'done', false, [['Digest writer', '07:31', '4,120 runs yesterday, 11 failed, $38.20 spent, 5 cards open.', 'bot', 'DW']], run('daily-digest'))],
      sent: [M('d4', 'To Alex Brandt', '', 'sent', '07:31', 'Morning digest', 'An email and a note in the admin', 'digest', 'done', false, [['Digest writer', '07:31', '4,120 runs yesterday, 11 failed, $38.20 spent, 5 cards open.', 'bot', 'DW']])]
    }
  };
  // The mailbox of a team as it stands now: what arrived since the start, and what the viewer did to items.
  D.mailNow = function (t, S, T) {
    var base = D.mail[t.id] || { open: [], later: [], done: [], sent: [] }; var x = (S.b_mail || {})[t.id] || {};
    var all = [];
    ['open', 'later', 'done', 'sent'].forEach(function (k) { (base[k] || []).forEach(function (m) { all.push([k, m]); }); });
    if (t.id === 'newsroom' && T >= 25) { all.unshift(['open', M('n0', 'Jonas Weber', '', 'work', 'now', 'Can the team draft a post about the new docs search?', 'Slack · direct message · linked', '', 'new', true, [['Jonas Weber', 'now', 'The docs search is live. Can the team draft a short post about it?'], ['The mailbox', 'now', 'It arrived a moment ago. The lead takes it when it is free.', 'sys']])]); }
    (x.said || []).forEach(function (m) { all.unshift(['open', M(m.id, 'You', '', 'work', 'now', m.text, 'Written in the admin, to ' + m.to, t.lead, 'new', true, [['You', 'now', m.text], ['The mailbox', 'now', 'It is read on the next wake.', 'sys']])]); });
    var out = { inbox: [], working: [], waiting: [], later: [], done: [], sent: [] };
    all.forEach(function (pair) {
      var m = pair[1]; var c = x[m.id]; var box = pair[0];
      if (m.state === 'failed' && (S.b_fail || {})[m.failKey] === 'sent') { var d = {}; Object.keys(m).forEach(function (k) { d[k] = m[k]; }); d.state = 'done'; d.unread = false; d.where = 'Delivered after a retry'; d.thread = m.thread.concat([['GitHub', 'now', 'Accepted. The comments are posted.', 'sys']]); m = d; }
      if (c) { var o = {}; Object.keys(m).forEach(function (k) { o[k] = m[k]; }); if (c.holder !== undefined) { o.holder = c.holder; } if (c.rows) { o.thread = m.thread.concat(c.rows); } if (c.where) { o.where = c.where; } o.unread = false;
        if (c.state) { o.state = c.state; box = c.state === 'done' ? 'done' : (c.state === 'away' ? 'sent' : (c.state === 'later' ? 'later' : 'open')); }
        m = o; }
      if (box === 'open') { out.inbox.push(m); if (m.state === 'working') { out.working.push(m); } if (m.state === 'waiting' || m.state === 'draft') { out.waiting.push(m); } }
      else { out[box].push(m); }
    });
    return out;
  };
  // What a bot holds now: the open items of its team that are in its hands.
  D.heldItems = function (b, S, T) { var t = D.teamAny(b.team, S); return D.mailNow(t, S, T).inbox.filter(function (m) { return m.holder === b.id; }); };
  // Platforms a site talks on. state: on (connected), connecting, off (plugin not installed)
  D.platforms = [
    { key: 'telegram', a: 'T', name: 'Telegram', acct: '@mishka_newsroom_bot', nums: [['5', 'rooms'], ['2', 'teams'], ['7', 'linked']], state: 'on', tone: 'b' },
    { key: 'discord', a: 'D', name: 'Discord', acct: 'Mishka Community', nums: [['3', 'rooms'], ['1', 'team'], ['12', 'linked']], state: 'on', tone: 'l' },
    { key: 'slack', a: 'S', name: 'Slack', acct: 'mishka workspace', nums: [['4', 'rooms'], ['4', 'teams'], ['9', 'linked']], state: 'on', tone: 'g' },
    { key: 'github', a: 'G', name: 'GitHub issues', acct: 'mishka-group', nums: [['6', 'repos'], ['1', 'team'], ['4', 'linked']], state: 'on', tone: 'n' },
    { key: 'telegram2', a: 'T', name: 'Telegram, a second bot', acct: '@mishka_support_bot', nums: [['0', 'rooms'], ['0', 'teams'], ['0', 'linked']], state: 'connecting', tone: 'b', step: 'step 4 of 5', platform: 'telegram' },
    { key: 'x', a: 'X', name: 'X direct messages', acct: 'the plugin is not installed', nums: [['0', 'rooms'], ['0', 'teams'], ['0', 'linked']], state: 'off', tone: 'n' }
  ];
  var RULES = function (a) { return a.map(function (r) { return { k: r[0], t: r[1], v: r[2], opts: r[3] }; }); };
  var WHO = ['Everyone in the chat', 'Linked people', 'Linked editors', 'A role there', 'Only in the admin'];
  var MAY = ['Runs alone', 'Asks first', 'Never'];
  D.channels = {
    telegram: { key: 'telegram', name: 'Telegram', sub: '@mishka_newsroom_bot · connected by Lena Fischer on 2 Nov', icon: 'send', tone: 'b', noun: 'Messages', listen: ['Only what is meant for it', 'Privacy mode is on. Change it on the connect page.'],
      stats: [['Rooms', '5', '1 channel, 1 group, 3 direct chats'], ['Teams living here', '2', 'Newsroom, Support desk'], ['Linked people', '7 of 23', 'the rest are guests'], ['Messages today', 214, '96 in, 118 out']],
      facts: [['Account', '@mishka_newsroom_bot'], ['Connection', 'Telegram bot · secret sealed'], ['Messages arrive by', 'Webhook, signature checked'], ['A guest', 'Is answered, cannot give work'], ['Health', 'Last message 2 min ago']], conn: 'Telegram',
      rooms: [['Mishka news', 'A channel · the team posts, people read', 'newsroom', '1,204 members', 'Asks first', 'ask'], ['Lena Fischer', 'A direct chat · linked, an editor', 'newsroom', 'may give work', 'Replies alone', 'ok', 'lena'], ['Jonas Weber', 'A direct chat · linked', 'newsroom', 'may send links', 'Replies alone', 'ok', 'jonas'], ['A guest', 'A direct chat · not linked', 'newsroom', 'is answered only', 'Replies alone', 'n'], ['Support chat', 'A group · customers write here', 'support', '86 members', 'Replies alone', 'ok']],
      log: [['14:18', 'out · to Lena Fischer · a decision card: approve the post', 'sent', 'ok'], ['14:15', 'in · Lena Fischer · a link to draft', 'woke Newsroom', 'ok'], ['14:11', 'in · a guest · asks to publish a post', 'answered, no work', 'n'], ['13:40', 'out · to Mishka news · post announcement', 'waits for a person', 'warn'], ['13:02', 'in · Support chat · a refund question', 'woke Support desk', 'ok'], ['12:47', 'in · unknown sender · a link with a script', 'refused', 'bad']],
      feed: [['in · Lena Fischer · "thanks, looks good"', 'no work, answered', 'n'], ['in · Support chat · where is my parcel?', 'woke Support desk', 'ok'], ['out · to Support chat · an answer with the tracking link', 'sent', 'ok'], ['in · a guest · /start', 'answered: how to link', 'n']],
      rules: RULES([['p1', 'People: mention a team or write to it', 'Everyone in the chat', WHO], ['p2', 'People: give a team work', 'Linked editors', WHO], ['p3', 'People: answer a decision card', 'Linked people', WHO], ['b1', 'Bots: read every message of a group', 'Off, a setting', ['Off, a setting']], ['b2', 'Bots: post by themselves', 'Asks first', MAY], ['b3', 'Bots: send a direct message', 'Asks first', MAY]]),
      linked: ['lena', 'jonas', 'mina', 'sara', 'tara', 'paul', 'alex'], guests: 16, link: 'Open t.me/mishka_newsroom_bot?start=CODE, or send /start CODE to the bot in a private chat.' },
    slack: { key: 'slack', name: 'Slack', sub: 'mishka workspace · connected by Oscar Ribeiro on 30 Oct', icon: 'chat', tone: 'g', noun: 'Messages', listen: ['Mentions and direct messages', 'Slack has one way. It never reads a whole channel.'],
      stats: [['Rooms', '4', '3 channels and the direct messages'], ['Teams living here', '4', 'Newsroom, Support desk, Release crew, Digest writer'], ['Linked people', '9 of 64', 'the rest are guests'], ['Messages today', 148, '71 in, 77 out']],
      facts: [['Workspace', 'mishka'], ['Connection', 'Your own Slack app · token and signing secret sealed'], ['Messages arrive by', 'Events API, signature checked'], ['It can read', 'Mentions and direct messages, nothing else'], ['Health', 'Last event 4 min ago']], conn: 'Slack',
      rooms: [['#support', 'Customers and the team', 'support', 'everyone', 'Replies in the thread', 'ok'], ['#releases', 'CI and deploy news', 'release', 'linked developers', 'Asks first', 'ask'], ['#general', 'It answers only a mention', 'newsroom', 'everyone', 'Replies in the thread', 'ok'], ['Direct messages', 'Anyone in the workspace can write to it', 'newsroom', 'linked people may give work', 'Replies alone', 'ok']],
      log: [['14:08', 'in · #support · a mention with a refund question', 'woke Support desk', 'ok'], ['14:02', 'in · #general · a mention about a title', 'reply ready, asks first', 'warn'], ['13:31', 'in · the same delivery again', 'dropped, seen before', 'n'], ['12:55', 'in · a request with a wrong signature', 'refused', 'bad']],
      feed: [['in · #support · a mention: is the shop down?', 'woke Support desk', 'ok'], ['out · #support · an answer in the thread', 'sent', 'ok'], ['in · a direct message from Jonas Weber', 'woke Newsroom', 'ok'], ['in · the same delivery again', 'dropped, seen before', 'n']],
      rules: RULES([['p1', 'People: mention a team in a channel', 'Everyone in the chat', WHO], ['p2', 'People: give a team work', 'Linked editors', WHO], ['p3', 'People: answer a decision card', 'Linked people', WHO], ['b1', 'Bots: read every message', 'Never', ['Never']], ['b2', 'Bots: post by themselves', 'Asks first', MAY], ['b3', 'Bots: send a direct message', 'Asks first', MAY]]),
      linked: ['lena', 'jonas', 'oscar', 'sara', 'tara', 'ben', 'paul', 'mina', 'alex'], guests: 55, link: 'Send /link CODE to the app in a direct message.' },
    discord: { key: 'discord', name: 'Discord', sub: 'Mishka Community · connected by Oscar Ribeiro on 28 Oct', icon: 'chat', tone: 'l', noun: 'Commands', listen: ['Commands and buttons', 'Mentions and direct messages are off. Turn them on from the connect page.'],
      stats: [['Rooms', '3', '2 channels and the direct chat'], ['Teams living here', '1', 'Newsroom'], ['Linked people', '12 of 310', 'the rest are guests'], ['Commands today', 61, '44 /ask, 17 button presses']],
      facts: [['Server', 'Mishka Community'], ['Connection', 'Your own Discord application · token sealed'], ['Messages arrive by', 'Commands and buttons over HTTPS, signature checked'], ['Mentions and direct messages', 'Off, a setting. They need one connection that stays open'], ['A role there', '"Editors" may give work'], ['Health', 'Last command 9 min ago']], conn: 'Discord',
      rooms: [['#blog-drafts', 'Editors ask the Newsroom here', 'newsroom', 'role: Editors', 'Answers under the command', 'ok'], ['#support', 'Questions from the community', 'newsroom', 'everyone', 'Answers under the command', 'ok'], ['Direct chat with the bot', '/ask and /link work here too', 'newsroom', 'linked people', 'Answers alone', 'ok']],
      log: [['14:03', 'in · #support · /ask about a title', 'woke Newsroom', 'ok'], ['13:20', 'in · #blog-drafts · role Editors · Give to the team', 'woke Newsroom', 'ok'], ['12:02', 'in · /link with a code', 'linked, shown only to them', 'ok'], ['11:30', 'in · a request with a wrong signature', 'refused', 'bad']],
      feed: [['in · #support · /ask how do I add a site?', 'woke Newsroom', 'ok'], ['out · #support · an answer under the command', 'sent', 'ok'], ['in · a button press on a card', 'recorded', 'ok'], ['in · /link with a code that ended', 'refused, shown only to them', 'n']],
      rules: RULES([['p1', 'People: ask a team with /ask', 'Everyone in the chat', WHO], ['p2', 'People: give a team work', 'A role there', WHO], ['p3', 'People: answer a decision card', 'Only in the admin', WHO], ['b1', 'Bots: read every message', 'Never', ['Never']], ['b2', 'Bots: post by themselves', 'Asks first', MAY], ['b3', 'Bots: read a mention or a direct message', 'Off, a setting', ['Off, a setting']]]),
      linked: ['lena', 'oscar', 'sara', 'jonas', 'mina', 'ben', 'tara', 'yuki', 'paul', 'rosa', 'karim', 'alex'], guests: 298, link: 'Run /link CODE in the server or in the direct chat with the bot. Only you see the answer.' },
    github: { key: 'github', name: 'GitHub issues', sub: 'mishka-group · connected by Oscar Ribeiro on 14 Oct', icon: 'git', tone: 'n', noun: 'Events', listen: ['Issues, comments and labels of 6 repositories', 'Chosen when the GitHub app was installed.'],
      stats: [['Repositories', '6', 'of the mishka-group organization'], ['Teams living here', '1', 'Release crew'], ['Linked people', '4 of 9', 'the rest are guests'], ['Events today', 37, '29 in, 8 out']],
      facts: [['Organization', 'mishka-group'], ['Connection', 'A GitHub app · key sealed'], ['Events arrive by', 'Webhook, signature checked'], ['It may', 'Read issues, comment, push to its own branches'], ['Health', 'Last event 12 min ago']], conn: 'GitHub',
      rooms: [['mishka_cms_core', 'Issues and pull requests', 'release', 'linked developers', 'Comments alone', 'ok'], ['mishka_gervaz', 'Issues and pull requests', 'release', 'linked developers', 'Comments alone', 'ok'], ['mishka_installer', 'Issues only', 'release', 'linked developers', 'Asks first', 'ask'], ['3 more repositories', 'Read only', 'release', 'nobody may give work', 'Never', 'n']],
      log: [['14:02', 'in · mishka_gervaz · the test job failed on main', 'waits, the team is held', 'warn'], ['11:20', 'out · mishka_gervaz · a pull request', 'opened after a person said yes', 'ok'], ['09:41', 'in · mishka_cms_core · label agent:fix on issue 412', 'started "Fix an issue"', 'ok'], ['08:15', 'in · a delivery with a wrong signature', 'refused', 'bad']],
      feed: [['in · mishka_cms_core · a comment on issue 412', 'no work, a comment alone starts nothing', 'n'], ['in · mishka_gervaz · checks finished', 'waits, the team is held', 'warn'], ['in · mishka_installer · a new issue', 'recorded', 'ok']],
      rules: RULES([['p1', 'People: mention the team in an issue', 'Linked people', WHO], ['p2', 'People: give a team work with a label', 'Linked editors', WHO], ['p3', 'People: answer a decision card', 'Only in the admin', WHO], ['b1', 'Bots: read every issue and comment', 'Runs alone', MAY], ['b2', 'Bots: comment by themselves', 'Runs alone', MAY], ['b3', 'Bots: open a pull request', 'Asks first', MAY]]),
      linked: ['oscar', 'ben', 'lena', 'alex'], guests: 5, link: 'Comment "/link CODE" on any issue. The comment is removed at once.',
      failed: { n: 3, text: 'GitHub answered 403 for mishka_installer: the app has no access to that repository any more. The comments wait and nothing is lost.', fix: 'Give the GitHub app access to mishka_installer again, then send them again.' } }
  };
  D.chan = function (key) {
    var k = String(key || 'telegram').toLowerCase().replace(/\s.*/, ''); if (D.channels[k]) { return D.channels[k]; }
    var name = String(key); name = name.charAt(0).toUpperCase() + name.slice(1);
    return { key: k, name: name, sub: 'No account of this platform is connected on this site', icon: 'chat', tone: 'n', noun: 'Messages', unknown: true, listen: ['Nothing yet', 'Connect an account first.'], stats: [['Rooms', '0', 'none yet'], ['Teams living here', '0', 'none yet'], ['Linked people', '0', 'none yet'], ['Messages today', 0, 'none']], facts: [['Account', 'none'], ['Connection', 'none'], ['Health', 'not connected']], conn: name, rooms: [], log: [], feed: [], rules: [], linked: [], guests: 0, link: '' };
  };
  // What a team may do and be asked on one platform. The Rooms tab of a team edits these.
  D.teamRules = {
    telegram: { people: [['Mention the team or write to it', 'Everyone in the chat'], ['Send it a link to draft', 'Linked people'], ['Give it work', 'Linked editors'], ['Answer its decision cards', 'Linked people']], bot: [['Read messages that mention them', 'Runs alone'], ['Read every message of a group', 'Off, a setting'], ['Reply in the same chat', 'Runs alone'], ['Post by themselves', 'Asks first'], ['Send a direct message', 'Asks first'], ['Send files', 'Runs alone']], linkedText: '7 of 23 people here linked their account' },
    slack: { people: [['Mention the team in a channel', 'Everyone in the chat'], ['Write to it directly', 'Everyone in the chat'], ['Give it work', 'Linked editors'], ['Answer its decision cards', 'Linked people']], bot: [['Read messages that mention them', 'Runs alone'], ['Read every message', 'Never'], ['Reply in the thread that asked', 'Runs alone'], ['Post by themselves', 'Asks first'], ['Send a direct message', 'Asks first'], ['Send files', 'Runs alone']], linkedText: '9 of 64 people here linked their account' },
    discord: { people: [['Ask the team with /ask', 'Everyone in the chat'], ['Give it a message, from the menu of that message', 'A role there'], ['Give it work', 'A role there'], ['Answer its decision cards', 'Only in the admin']], bot: [['Receive commands and button presses', 'Runs alone'], ['Read a mention or a direct message', 'Off, a setting'], ['Read every message', 'Never'], ['Answer under the command', 'Runs alone'], ['Post by themselves', 'Asks first'], ['Send files', 'Asks first']], linkedText: '12 of 310 members linked their account' },
    github: { people: [['Mention the team in an issue', 'Linked people'], ['Give it work with a label', 'Linked editors'], ['Answer its decision cards', 'Only in the admin']], bot: [['Read issues and comments', 'Runs alone'], ['Comment by themselves', 'Runs alone'], ['Push to its own branch', 'Runs alone'], ['Open a pull request', 'Asks first'], ['Merge', 'Never']], linkedText: '4 of 9 people here linked their account' }
  };
  D.CHWHO = WHO; D.MAYDO = MAY; D.CHFIXED = { 'Off, a setting': 1, 'Never': 1 };
  // Access: what a role in a project allows.
  D.PROLES = [['Viewer', 'Sees workflows, runs and notes of the project.'], ['Runner', 'Also starts a run by hand and answers cards sent to them.'], ['Editor', 'Also builds and changes drafts, bots and notes.'], ['Publisher', 'Also publishes a version, sets triggers and lowers a level.']];
  D.personMore = function (p) {
    var role = (p.may[0] || 'Viewer in ' + p.project).split(' in ')[0]; var roles = [[p.project, role === 'Every role, as the owner' ? 'Owner' : role]];
    if (p.id === 'lena') { roles.push(['Marketing', 'Runner']); } if (p.id === 'oscar') { roles.push(['Operations', 'Editor']); } if (p.id === 'alex') { roles = D.projects.map(function (x) { return [x[0], 'Owner']; }); }
    var wfs = D.workflows.filter(function (w) { return w.owner === p.id; }); var bots = D.bots.filter(function (b) { return D.botOwner(b) === p.id; });
    var acts = { lena: [['Answered "Approve the post: what is new in the installer"', '11:40', 'ok', 'card'], ['Published v14 of "Publish a post from a URL"', '2 days ago', 'info', 'change'], ['Asked to raise "Share a published post" to level 3', '14 Oct', 'info', 'change'], ['Paired a MacBook as their own agent', '9 Oct', 'mute', 'change']],
      oscar: [['Paused the Release crew: until the CVE fix is merged', '13:40', 'warn', 'change'], ['Started "Nightly CVE check" by hand', '14:02', 'info', 'run'], ['Merged the pull request of Release watcher', '11:20', 'ok', 'card'], ['Connected Slack and Discord', '28 Oct', 'mute', 'change']],
      sara: [['Answered "Refund above the limit: order 20377"', 'yesterday', 'ok', 'card'], ['Changed the limit of "Refund helper" to $100', 'last week', 'info', 'change']],
      alex: [['Raised "Order confirmation" to level 4', '14 Oct', 'ok', 'change'], ['Set the site budget to $600 a month', '1 Nov', 'info', 'change'], ['Gave Nora Hale the role Viewer in Content', '9 Nov', 'mute', 'change']] }[p.id] || (p.maker ? [['Started a run by hand', 'today', 'info', 'run'], ['Changed a draft', p.seen, 'mute', 'change']] : [['Opened Automation', p.seen, 'mute', 'change']]);
    return { roles: roles, wfs: wfs, bots: bots, acts: acts, machine: p.agent ? p.agent.replace('own agent: ', '') : '', answerTime: p.answered ? (p.id === 'lena' ? '9 minutes' : (p.id === 'alex' ? '3 hours' : '40 minutes')) : 'n/a' };
  };
  })();
