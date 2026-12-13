  // Forms of the bots and people pages. Each returns a definition for the shared form window.
  (function () {
  var MODELS = ['Claude Haiku 5.5', 'Claude Sonnet 5.5', 'Claude Opus 5.5', 'Claude Fable 5.2'];
  var TOOLS = ['knowledge.search', 'web.fetch', 'blog.read_posts', 'blog.create_post', 'blog.publish_post', 'media.upload', 'helpdesk.read_ticket', 'helpdesk.reply', 'shop.find_order', 'shop.refund', 'github.read_checks', 'repo.search', 'repo.write_branch', 'github.open_pull_request', 'telegram.send_message', 'slack.send_message', 'mail.send'];
  var SKILLS = ['mishka-blog-style', 'humanizer', 'brand-voice', 'support-tone', 'refund-policy', 'read-a-stack-trace', 'write-a-small-fix', 'plain-numbers'];
  var MEMS = ['Site memory', 'Mishka Automation', 'Content project notes', 'Support project notes', 'Engineering project notes'];
  var SCHED = [['none', 'No schedule: it wakes only when something reaches it'], ['weekdays 09:40', 'Weekdays at 09:40'], ['every day 07:30', 'Every day at 07:30'], ['every day 08:00', 'Every day at 08:00'], ['every night 01:30', 'Every night at 01:30']];
  var ini = function (name) { var p = String(name).trim().split(/\s+/); return (p[0].charAt(0) + (p[1] ? p[1].charAt(0) : p[0].charAt(1) || '')).toUpperCase(); };
  var approvers = function () { return D.people.filter(function (p) { return p.approver; }).map(function (p) { return [p.id, p.name + ' · ' + p.role]; }); };
  D.BF = {}; D.BMODELS = MODELS; D.BTOOLS = TOOLS;
  D.BF.newTeam = function (H) {
    return { title: 'New team', sub: 'A few bots with one job, one mailbox, one budget and a lead. A person answers for it.', icon: 'users', w: 820, submit: 'Create the team', busy: 'Creating…',
      note: 'The team starts held until its lead has a model and a first room, so nothing runs by surprise.',
      tabs: ['The team', 'Its bots', 'Budget and level', 'Where it lives'],
      fields: [
        { tab: 0, k: 'name', label: 'Name', kind: 'text', req: true, len: 40, ph: 'Docs crew' },
        { tab: 0, k: 'project', label: 'Project', kind: 'select', req: true, val: 'Content', opts: D.projects.map(function (p) { return p[0]; }), help: 'The project decides who may see the team and give it work.' },
        { tab: 0, k: 'job', label: 'Its one job', kind: 'area', rows: 2, req: true, len: 160, ph: 'Keep the product docs in step with each release.', help: 'One sentence. A team with two jobs should be two teams.' },
        { tab: 0, k: 'owner', label: 'Who answers for it', kind: 'select', span: 2, req: true, val: 'lena', opts: approvers(), help: 'This person gets its questions, hears when it is held, and may lift a hold.' },
        { tab: 0, k: 'from', label: 'Start from', kind: 'cards', cols: 3, val: 'empty', opts: [['empty', 'An empty team', 'You add the lead and the members yourself.'], ['newsroom', 'Like Newsroom', 'A lead that writes, with a checker, a title helper and a translator.'], ['support', 'Like Support desk', 'A lead that sorts, with an answerer and a refund helper.']] },
        { tab: 1, k: 'leadKind', label: 'The lead', kind: 'cards', cols: 2, val: 'new', opts: [['new', 'A new bot', 'It gets the model and the persona you choose here.'], ['old', 'A bot that works alone now', 'It joins as the lead and keeps its tools.']] },
        { tab: 1, k: 'leadName', label: 'Name of the lead', kind: 'text', req: true, val: '', ph: 'Docs lead', when: { k: 'leadKind', is: 'new' } },
        { tab: 1, k: 'leadModel', label: 'Its model', kind: 'select', val: 'Claude Sonnet 5.5', opts: MODELS, when: { k: 'leadKind', is: 'new' }, help: 'A lead plans and splits work, so it gets the stronger model. Members can use a cheaper one.' },
        { tab: 1, k: 'leadBot', label: 'Which bot', kind: 'select', span: 2, val: 'digest', opts: [['digest', 'Digest writer · works alone']], when: { k: 'leadKind', is: 'old' } },
        { tab: 1, k: 'members', label: 'Members to add now', kind: 'multi', val: [], opts: ['A fact checker', 'A title and tags helper', 'A translator', 'An answerer from the docs', 'A tagger'], help: 'Each member keeps one narrow role. You can add more later, three or four bots work best.' },
        { tab: 1, k: 'depth', label: 'A handoff may go', kind: 'select', val: '2', opts: [['1', '1 deep: the lead to a member'], ['2', '2 deep: a member may ask one more'], ['3', '3 deep']], help: 'Never in a circle. Deeper chains cost more and are harder to follow.' },
        { tab: 1, k: 'stuck', label: 'When a bot wakes 3 times on one item with no progress', kind: 'select', val: 'ask', opts: [['ask', 'It stops and asks the person who answers'], ['lead', 'It gives the item back to the lead']] },
        { tab: 2, k: 'cap', label: 'Budget a month, for the whole team', kind: 'num', unit: 'USD', req: true, val: 20, min: 1, max: 500, help: 'One budget for all its bots. The site has $187.40 left this month.' },
        { tab: 2, k: 'warn', label: 'Warn at', kind: 'select', val: '80', opts: [['50', '50%'], ['80', '80%'], ['95', '95%']] },
        { tab: 2, k: 'atLimit', label: 'When it is reached', kind: 'select', span: 2, val: 'hold', opts: [['hold', 'Hold the team and ask the person who answers'], ['cheap', 'Switch to the cheaper model first, then hold']], help: 'A held team starts nothing. Mail keeps arriving and waits.' },
        { tab: 2, k: 'level', label: 'How much may the team do alone?', kind: 'level', val: 1, max: 2, help: 'One level for the team. A member can be lower, never higher. A new team starts at level 1 or 2.' },
        { tab: 3, k: 'plats', label: 'Platforms it may live on', kind: 'multi', val: [], opts: ['Telegram', 'Slack', 'Discord', 'GitHub issues'], help: 'You pick its rooms on the Rooms tab of the team. Without a room it gets work only from the admin, a schedule or a signal.' },
        { tab: 3, k: 'mention', label: 'In a channel, a mention alone gives no work', kind: 'toggle', val: true, note: 'The team may answer a mention. Work starts only when a linked person with the right role asks for it.' },
        { tab: 3, k: 'post', label: 'Posting by itself', kind: 'select', span: 2, val: 'ask', opts: [['ask', 'Asks first'], ['alone', 'Runs alone'], ['never', 'Never']], help: 'A reply in the chat that asked is not "by itself". This is about the first message of a thread.' }
      ],
      done: function (v) {
        var n = (H.S.b_teams || []).length + 1; var id = 'team-' + n; var lead = v.leadKind === 'old' ? v.leadBot : 'bot-t' + n;
        var team = { id: id, name: v.name, project: v.project, job: v.job, owner: v.owner, level: v.level, spent: 0, cap: Number(v.cap), mail: 0, wakes: 0, asked: 0, lead: lead, leadJob: 'takes the work and splits it', sources: (v.plats && v.plats.length ? v.plats.map(function (p) { return 'People in ' + p; }) : ['The admin']), members: [], hands: [], rooms: {}, warn: v.warn, atLimit: v.atLimit, isNew: true };
        var bots = (H.S.b_bots || []).slice(); var move = {};
        var ledit = {}; if (v.leadKind === 'new') { bots.push({ id: lead, name: v.leadName, i: ini(v.leadName), tone: 'l', awake: false, team: id, role: 'Lead', job: 'Leads ' + v.name + '.', level: v.level, holds: 0, spend: 0, share: 0, wakes: 0, asked: 0, model: v.leadModel, isNew: true }); } else { move[lead] = id; ledit[lead] = Object.assign({}, (H.S.b_edit || {})[lead] || {}, { leadOf: id }); }
        (v.members || []).forEach(function (m, i) { var nm = m.replace(/^An? /, ''); nm = nm.charAt(0).toUpperCase() + nm.slice(1); bots.push({ id: 'bot-t' + n + 'm' + i, name: nm, i: ini(nm), tone: ['b', 'g', 'a', 'n'][i % 4], awake: false, team: id, role: 'Member', job: 'A member of ' + v.name + '.', level: Math.min(1, v.level), holds: 0, spend: 0, share: 0, wakes: 0, asked: 0, isNew: true }); });
        var tc = {}; tc[id] = { depth: v.depth, stuck: v.stuck };
        H.put({ b_teams: (H.S.b_teams || []).concat([team]), b_bots: bots, b_move: move, b_edit: ledit, b_tcfg: tc, sel: { team: id } });
        H.toast('The team "' + v.name + '" was created. It is held until its lead has a first room.', { href: 'Team.dc.html', linkText: 'Open it' });
      } };
  };
  D.BF.newBot = function (H, teamId) {
    var teams = D.teamsAll(H.S).filter(function (t) { return !t.solo; }).map(function (t) { return [t.id, t.name + ' · ' + t.project]; });
    return { title: teamId ? 'Add a bot to the team' : 'New bot', sub: 'A bot has its own account, so everything it does shows under its name.', icon: 'bot', w: 820, submit: teamId ? 'Add the bot' : 'Create the bot', busy: 'Creating…',
      note: 'It starts asleep. It wakes for the first time when something reaches it.',
      tabs: ['Who it is', 'What it may use', 'When it wakes'],
      fields: [
        { tab: 0, k: 'name', label: 'Name', kind: 'text', req: true, len: 40, ph: 'Release notes writer' },
        { tab: 0, k: 'team', label: 'Team', kind: 'select', val: teamId || 'solo', opts: [['solo', 'On its own: it reports to its owner']].concat(teams), help: 'In a team it is a member: it works on what the lead hands it.' },
        { tab: 0, k: 'job', label: 'Its one narrow job', kind: 'area', rows: 2, req: true, len: 160, ph: 'Writes the release notes from the merged pull requests.' },
        { tab: 0, k: 'words', label: 'Its role, in its own words', kind: 'area', rows: 3, ph: 'I read the merged pull requests of a release and write the notes. I never publish. I give the draft to my lead.', help: 'This is the start of its prompt. Write what it does, what it never does, and who it asks.' },
        { tab: 0, k: 'model', label: 'Model', kind: 'select', val: 'Claude Haiku 5.5', opts: MODELS },
        { tab: 0, k: 'fallback', label: 'When that model is down', kind: 'select', val: 'Claude Sonnet 5.5', opts: ['none'].concat(MODELS) },
        { tab: 0, k: 'persona', label: 'Persona', kind: 'text', ph: 'short and exact', help: 'A few words about its tone.' },
        { tab: 0, k: 'owner', label: 'Owner', kind: 'select', val: 'lena', opts: approvers(), when: { k: 'team', is: 'solo' }, help: 'A bot on its own needs a person who answers for it.' },
        { tab: 1, k: 'tools', label: 'Tools it may call', kind: 'multi', val: ['knowledge.search'], opts: TOOLS, help: 'A tool that changes something outside starts as "Asks first". You change the policy of each tool on the page of the bot.' },
        { tab: 1, k: 'skills', label: 'Skills', kind: 'multi', val: [], opts: SKILLS },
        { tab: 1, k: 'mems', label: 'Memories it may read', kind: 'multi', val: ['Site memory'], opts: MEMS },
        { tab: 1, k: 'level', label: 'Level', kind: 'level', val: 1, max: 2, help: 'In a team it can be lower than the team, never higher.' },
        { tab: 2, k: 'sched', label: 'Its own schedule', kind: 'select', span: 2, val: 'none', opts: SCHED },
        { tab: 2, k: 'atOnce', label: 'Runs at once, at most', kind: 'num', val: 1, min: 1, max: 10 },
        { tab: 2, k: 'perDay', label: 'Wakes a day, at most', kind: 'num', val: 30, min: 1, max: 500 },
        { tab: 2, k: 'runMin', label: 'A run ends after', kind: 'num', unit: 'minutes', val: 10, min: 1, max: 120 },
        { tab: 2, k: 'i', kind: 'info', text: 'The same reason twice makes one wake. A wake for a busy bot waits until it is free.' }
      ],
      done: function (v) {
        var id = 'bot-' + ((H.S.b_bots || []).length + 1);
        var bot = { id: id, name: v.name, i: ini(v.name), tone: 'l', awake: false, team: v.team, role: v.team === 'solo' ? 'Alone' : 'Member', job: v.job, words: v.words || '', level: v.level, holds: 0, spend: 0, share: 0, wakes: 0, asked: 0, model: v.model, fallback: v.fallback, persona: v.persona || 'short and exact', tools: (v.tools || []).map(function (t) { return [t, /publish|send|refund|open_pull|reply|write/.test(t) ? 1 : 0]; }), skills: v.skills || [], memories: v.mems || [], schedule: v.sched, caps: [Number(v.atOnce), Number(v.perDay), Number(v.runMin)], owner: v.team === 'solo' ? v.owner : undefined, isNew: true, last: [] };
        H.put({ b_bots: (H.S.b_bots || []).concat([bot]), sel: { bot: id, team: v.team } });
        H.toast('"' + v.name + '" was created. It is asleep until something reaches it.', { href: 'Bot.dc.html', linkText: 'Open it' });
      } };
  };
  D.BF.teamBudget = function (H, t) {
    var cap = D.teamCap(t, H.S); var held = D.holdsOf(t, H.S).some(function (h) { return h.id === 'budget'; });
    return { title: 'Budget of ' + t.name, sub: 'One budget a month for all bots of the team.', icon: 'coin', w: 620, submit: 'Save the budget',
      note: held ? 'A budget above what it spent lifts the hold "Budget reached".' : '',
      fields: [
        { k: 'i', kind: 'info', tone: held ? 'warn' : '', text: 'It spent ' + H.money(t.spent) + ' of ' + H.money(cap) + ' this month. The site has $187.40 left.' },
        { k: 'cap', label: 'Budget a month', kind: 'num', unit: 'USD', req: true, val: held ? Math.ceil(cap * 1.5) : cap, min: 1, max: 500, check: function (v) { return held && Number(v) <= t.spent ? 'It already spent ' + H.money(t.spent) + '. Choose more than that, or keep the team held.' : ''; } },
        { k: 'warn', label: 'Warn at', kind: 'select', val: String(t.warn || '80'), opts: [['50', '50%'], ['80', '80%'], ['95', '95%']] },
        { k: 'atLimit', label: 'When it is reached', kind: 'select', span: 2, val: t.atLimit || 'hold', opts: [['hold', 'Hold the team and ask the person who answers'], ['cheap', 'Switch to the cheaper model first, then hold']] },
        { k: 'why', label: 'Why (kept in the ledger)', kind: 'text', span: 2, req: held, ph: 'The CVE fix needs two more runs' }
      ],
      done: function (v) { var c = {}; c[t.id] = Number(v.cap); var te = {}; te[t.id] = Object.assign({}, (H.S.b_tedit || {})[t.id] || {}, { warn: v.warn, atLimit: v.atLimit, capWhy: v.why || '' }); var patch = { b_cap: c, b_tedit: te };
        if (held) { var h = {}; h[t.id] = Object.assign({}, (H.S.b_holds || {})[t.id] || {}, { budget: true }); patch.b_holds = h; }
        H.put(patch); H.toast('The budget of ' + t.name + ' is ' + H.money(v.cap) + ' a month.' + (held ? ' The hold "Budget reached" is lifted.' : '')); } };
  };
  D.BF.talk = function (H, t, b) {
    return { title: b ? 'Talk to ' + b.name : 'Talk to the lead of ' + t.name, sub: 'Your message lands in the mailbox of the team, like any other item.', icon: 'chat', w: 620, submit: 'Send it',
      note: 'It is read on the next wake. You see the answer in the mailbox and in your notifications.',
      fields: [
        { k: 'text', label: 'Your message', kind: 'area', rows: 4, req: true, len: 600, ph: 'Please stop drafting about pricing until Monday.' },
        { k: 'kind', label: 'What is it?', kind: 'seg', val: 'work', opts: [['work', 'Work to do'], ['rule', 'A rule to keep'], ['q', 'A question']] },
        { k: 'wake', label: 'Wake it now', kind: 'toggle', val: true, note: 'Off: it reads the message when something else wakes it.' },
        { k: 'i', kind: 'info', when: { k: 'kind', is: 'rule' }, text: 'A rule is saved as a note in the memory of the team, so it still holds after this talk.' }
      ],
      done: function (v) { var x = Object.assign({}, (H.S.b_mail || {})[t.id] || {}); x.said = (x.said || []).concat([{ id: 'me' + ((x.said || []).length + 1), to: b ? b.name : D.botAny(t.lead, H.S).name, text: v.text }]); var o = {}; o[t.id] = x; H.put({ b_mail: o });
        H.toast('Sent. It is in the mailbox of ' + t.name + '.', { href: 'Team.dc.html', linkText: 'Open the mailbox', go: H.go({ team: t.id }, { tab: 'mail' }) }); } };
  };
  D.BF.botEdit = function (H, b) {
    var t = D.teamAny(b.team, H.S); var m = D.botMore(b);
    return { title: 'Edit ' + b.name, sub: 'Changes take effect on its next wake.', icon: 'edit', w: 760, submit: 'Save the bot', tabs: ['Who it is', 'Limits'],
      fields: [
        { tab: 0, k: 'name', label: 'Name', kind: 'text', req: true, len: 40, val: b.name },
        { tab: 0, k: 'persona', label: 'Persona', kind: 'text', val: m.persona },
        { tab: 0, k: 'job', label: 'Its one narrow job', kind: 'area', rows: 2, req: true, len: 160, val: b.job },
        { tab: 0, k: 'words', label: 'Its role, in its own words', kind: 'area', rows: 4, val: m.words, help: 'The start of its prompt.' },
        { tab: 0, k: 'model', label: 'Model', kind: 'select', val: m.model, opts: MODELS.indexOf(m.model) < 0 ? [m.model].concat(MODELS) : MODELS },
        { tab: 0, k: 'fallback', label: 'When that model is down', kind: 'select', val: m.fallback, opts: ['none'].concat(MODELS) },
        { tab: 1, k: 'level', label: 'Level', kind: 'level', val: b.level, max: b.role === 'Alone' ? 4 : t.level, help: b.role === 'Alone' ? 'Going up needs evidence and a person who may raise levels.' : 'The team stands on level ' + t.level + '. A member can be lower, never higher.' },
        { tab: 1, k: 'sched', label: 'Its own schedule', kind: 'select', span: 2, val: m.schedule, opts: SCHED.some(function (s) { return s[0] === m.schedule; }) ? SCHED : [[m.schedule, m.schedule]].concat(SCHED) },
        { tab: 1, k: 'atOnce', label: 'Runs at once, at most', kind: 'num', val: m.caps[0], min: 1, max: 10 },
        { tab: 1, k: 'perDay', label: 'Wakes a day, at most', kind: 'num', val: m.caps[1], min: 1, max: 500 },
        { tab: 1, k: 'runMin', label: 'A run ends after', kind: 'num', unit: 'minutes', val: m.caps[2], min: 1, max: 120 }
      ],
      done: function (v) { var o = {}; o[b.id] = Object.assign({}, (H.S.b_edit || {})[b.id] || {}, { name: v.name, persona: v.persona, job: v.job, words: v.words, model: v.model, fallback: v.fallback, level: v.level, schedule: v.sched, caps: [Number(v.atOnce), Number(v.perDay), Number(v.runMin)] }); H.put({ b_edit: o }); H.toast('"' + v.name + '" was saved. It uses the changes on its next wake.'); } };
  };
  D.BF.botMove = function (H, b) {
    var here = D.teamAny(b.team, H.S);
    var hN = D.heldItems(b, H.S, H.T).length;
    return { title: 'Move ' + b.name + ' to another team', sub: 'It keeps its tools and its memories. It gets the budget and the level of the new team.', icon: 'swap', w: 620, submit: 'Move it',
      fields: [
        { k: 'team', label: 'New team', kind: 'select', span: 2, req: true, val: D.teamsAll(H.S).filter(function (t) { return t.id !== b.team; })[0].id, opts: D.teamsAll(H.S).filter(function (t) { return t.id !== b.team; }).map(function (t) { return [t.id, t.solo ? 'On its own: no team' : t.name + ' · ' + t.project + ' · level ' + t.level]; }) },
        { k: 'items', label: hN === 1 ? 'The item it holds now' : 'The ' + hN + ' items it holds now', kind: 'select', span: 2, val: 'lead', opts: [['lead', 'Go back to the lead of ' + here.name], ['with', 'Go with it']], when: { k: 'team', 'in': hN ? D.teamsAll(H.S).map(function (t) { return t.id; }) : [] } },
        { k: 'i', kind: 'info', tone: b.role === 'Lead' ? 'warn' : '', text: b.role === 'Lead' ? 'It is the lead of ' + here.name + '. A lead cannot be moved: choose a new lead on the page of the team first.' : 'It becomes a member. If its level is above the new team, it drops to the level of that team.' }
      ],
      done: function (v) { var o = {}; o[b.id] = v.team; H.put({ b_move: o, sel: { bot: b.id, team: v.team } }); H.toast(b.name + ' now works ' + (v.team === 'solo' ? 'on its own.' : 'in ' + D.teamAny(v.team, H.S).name + '.'), { undo: function () { var u = {}; u[b.id] = null; H.put({ b_move: u, sel: { team: b.team } }); } }); } };
  };
  D.BF.addTool = function (H, b) {
    var have = D.botMore(b).tools.map(function (t) { return t[0]; }).concat(((H.S.b_tools || {})[b.id] || []).map(function (t) { return t[0]; }));
    var rest = TOOLS.filter(function (t) { return have.indexOf(t) < 0; });
    return { title: 'Give ' + b.name + ' a tool', sub: 'Only tools of the library can be given. A tool it never needs should stay away.', icon: 'plug', w: 620, submit: 'Give the tool',
      fields: [
        { k: 'tool', label: 'Tool', kind: 'select', span: 2, req: true, val: rest[0] || '', opts: rest.length ? rest : [['', 'It already has every tool']], reqText: 'It already has every tool of the library.' },
        { k: 'pol', label: 'Policy', kind: 'seg', val: 'ask', opts: [['alone', 'Runs alone'], ['ask', 'Asks first'], ['never', 'Never']], help: 'A tool that changes something outside should start as "Asks first".' },
        { k: 'why', label: 'Why does it need it?', kind: 'text', span: 2, ph: 'To send the digest by email', len: 120 }
      ],
      done: function (v) { var o = {}; o[b.id] = ((H.S.b_tools || {})[b.id] || []).concat([[v.tool, v.pol === 'alone' ? 0 : (v.pol === 'ask' ? 1 : 2)]]); H.put({ b_tools: o }); H.toast(b.name + ' may use ' + v.tool + ' now.'); } };
  };
  D.BF.linkCode = function (H, ch) {
    return { title: 'Make a link code for ' + ch.name, sub: 'A person in a chat is a guest until they link their account of this site.', icon: 'link', w: 620, submit: 'Make the code',
      note: 'The code is shown once. It is sent only in a private place, never in a channel.',
      fields: [
        { k: 'who', label: 'For whom', kind: 'cards', cols: 2, val: 'one', opts: [['one', 'One person of this site', 'The code links only their account.'], ['any', 'Whoever has the code', 'For a group you invite by hand. Each use links one account after they sign in.']] },
        { k: 'person', label: 'Person', kind: 'select', span: 2, val: 'nora', opts: D.people.filter(function (p) { return ch.linked.indexOf(p.id) < 0; }).map(function (p) { return [p.id, p.name + ' · ' + p.role]; }), when: { k: 'who', is: 'one' } },
        { k: 'uses', label: 'How many times', kind: 'select', val: '5', opts: [['1', 'Once'], ['5', '5 times'], ['20', '20 times']], when: { k: 'who', is: 'any' } },
        { k: 'ttl', label: 'It ends after', kind: 'select', val: '15', opts: [['15', '15 minutes'], ['60', '1 hour'], ['1440', '24 hours']] },
        { k: 'send', label: 'Send it by email too', kind: 'toggle', val: false, note: 'To the address of their account on this site.' }
      ],
      done: function (v) { var code = ['7QK', 'M2F', '9XA', 'T4R'][(H.T % 4)] + '-' + ['2MF', 'K8D', 'P3W', 'B6N'][(H.T % 3)];
        H.set({ dr: { title: 'Link code: ' + code, sub: 'For ' + ch.name + ' · ends in ' + (v.ttl === '15' ? '15 minutes' : (v.ttl === '60' ? '1 hour' : '24 hours')), icon: 'link', tone: 'ok', chips: [[v.who === 'one' ? 'for ' + D.person(v.person).name : 'works ' + v.uses + ' times', 'info']],
          sections: [{ t: 'The code', code: code, codeTitle: 'Shown once' }, { t: 'How they use it', text: ch.link.replace(/CODE/g, code) }, { t: 'What happens then', list: [{ t: 'They sign in on this site, if they are not signed in', tone: 'info' }, { t: 'Their chat account is tied to their site account', tone: 'ok' }, { t: 'From then on their role decides what they may ask', tone: 'ok' }] }, { note: 'A code that was used, or that ended, answers "this code does not work" and says nothing more.', tone: 'mute' }],
          actions: [{ label: 'Done', kind: 'primary' }] } }); } };
  };
  D.BF.room = function (H, ch, r, i) {
    var x = ((H.S.b_rooms || {})[ch.key] || {})[i] || {};
    return { title: 'Room: ' + r[0], sub: r[1] + ' · ' + ch.name, icon: 'hash', w: 680, submit: 'Save the room',
      fields: [
        { k: 'team', label: 'The team that lives here', kind: 'select', span: 2, val: x.team || r[2], opts: D.teamsAll(H.S).map(function (t) { return [t.id, t.solo ? 'Digest writer · on its own' : t.name + ' · ' + t.project]; }).concat([['none', 'No team: messages here are answered with "nobody lives here"']]), help: 'One team for a room. Mail from this room lands in its mailbox.' },
        { k: 'work', label: 'Who may give it work here', kind: 'select', val: x.work || 'Linked editors', opts: D.CHWHO },
        { k: 'post', label: 'Posting by itself here', kind: 'select', val: x.post || (r[5] === 'ask' ? 'Asks first' : (r[5] === 'n' ? 'Never' : 'Runs alone')), opts: D.MAYDO, help: 'A team can be stricter in one room, never looser than the platform.' },
        { k: 'mention', label: 'Only answer when it is mentioned', kind: 'toggle', val: x.mention === undefined ? /only a mention|#general/.test(r[0] + r[1]) : x.mention, note: 'In a busy channel this keeps it quiet.' },
        { k: 'paused', label: 'Pause the team in this room', kind: 'toggle', val: !!x.paused, note: 'Messages are kept and answered when it is on again.' }
      ],
      done: function (v) { var all = Object.assign({}, (H.S.b_rooms || {})[ch.key] || {}); all[i] = v; var o = {}; o[ch.key] = all; H.put({ b_rooms: o }); H.toast('The room "' + r[0] + '" was saved.'); } };
  };
  D.BF.access = function (H) {
    return { title: 'Give a person access', sub: 'People come from the users of the CMS. Here you say what they may do in Automation.', icon: 'user', w: 680, submit: 'Give access',
      fields: [
        { k: 'person', label: 'Person', kind: 'select', span: 2, req: true, val: 'lisa', opts: [['lisa', 'Lisa Brandt · lisa@example.com'], ['david', 'David Cohen · david@example.com'], ['anton', 'Anton Sanders · anton@example.com']], help: 'Only users of this site who have no role in Automation yet.' },
        { k: 'project', label: 'Project', kind: 'select', req: true, val: 'Content', opts: D.projects.map(function (p) { return p[0]; }) },
        { k: 'role', label: 'Role in that project', kind: 'select', req: true, val: 'Runner', opts: D.PROLES.map(function (r) { return [r[0], r[0] + ': ' + r[1]]; }) },
        { k: 'answer', label: 'May answer decision cards', kind: 'toggle', val: false, note: 'Cards of that project can be sent to them.' },
        { k: 'cap', label: 'Budget a month', kind: 'num', unit: 'USD', req: true, val: 10, min: 0, max: 250, help: 'Runs they start and steps of their own agent count here. 0 means they cannot start a run that costs.' }
      ],
      done: function (v) { var names = { lisa: 'Lisa Brandt', david: 'David Cohen', anton: 'Anton Sanders' };
        var p = { id: v.person, name: names[v.person], role: v.role + ' in ' + v.project, project: v.project, may: [v.role + ' in ' + v.project, 'Open Automation'], made: ['nothing yet'], runs: 0, spend: [0, Number(v.cap)], answered: 0, waiting: 0, seen: 'never', maker: false, approver: !!v.answer, agent: '', isNew: true };
        H.put({ b_people: (H.S.b_people || []).filter(function (x) { return x.id !== p.id; }).concat([p]), sel: { person: p.id } }); H.toast(p.name + ' is a ' + v.role + ' in ' + v.project + ' now.', { href: 'Person.dc.html', linkText: 'Open them' }); } };
  };
  D.BF.roles = function (H, p, row) {
    return { title: row ? 'Role of ' + p.name + ' in ' + row[0] : 'Add a role for ' + p.name, sub: 'A role is given for one project. It takes effect at once.', icon: 'shield', w: 640, submit: 'Save the role',
      fields: [
        { k: 'project', label: 'Project', kind: 'select', req: true, val: row ? row[0] : D.projects[0][0], opts: D.projects.map(function (x) { return x[0]; }) },
        { k: 'role', label: 'Role', kind: 'cards', cols: 2, val: row ? (row[1] === 'Owner' ? 'Publisher' : row[1]) : 'Runner', opts: D.PROLES.map(function (r) { return [r[0], r[0], r[1]]; }) },
        { k: 'answer', label: 'May answer decision cards of this project', kind: 'toggle', val: p.approver, note: 'Off: cards are never sent to them.' },
        { k: 'raise', label: 'May raise a workflow up to', kind: 'select', span: 2, val: (function () { var m = (p.may || []).filter(function (x) { return x.indexOf('Raise to level') === 0; })[0]; return m ? m.replace('Raise to level ', '') : '0'; })(), opts: [['0', 'Cannot raise a level'], ['2', 'Level 2'], ['3', 'Level 3'], ['4', 'Level 4']], when: { k: 'role', is: 'Publisher' } }
      ],
      done: function (v) { var cur = ((H.S.b_roles || {})[p.id]) || D.personMore(p).roles; var next = cur.filter(function (r) { return r[0] !== v.project; }).concat([[v.project, v.role]]); var o = {}; o[p.id] = next;
        var top = next.some(function (r) { return r[1] === 'Publisher' || r[1] === 'Owner'; }); var old = (H.S.b_pflag || {})[p.id] || {}; var f = {}; f[p.id] = Object.assign({}, old, { approver: !!v.answer }); if (v.role === 'Publisher') { f[p.id].raise = v.raise; } if (!top) { f[p.id].raise = '0'; }
        H.put({ b_roles: o, b_pflag: f }); H.toast(p.name + ' is a ' + v.role + ' in ' + v.project + '.' + (v.answer ? '' : ' Cards are not sent to them.')); } };
  };
  D.BF.personBudget = function (H, p) {
    var cap = ((H.S.b_pcap || {})[p.id]) === undefined ? p.spend[1] : (H.S.b_pcap || {})[p.id];
    return { title: 'Budget of ' + p.name, sub: 'What this person may spend a month: the runs they start and the steps of their own agent.', icon: 'coin', w: 600, submit: 'Save the budget',
      fields: [
        { k: 'i', kind: 'info', text: p.name.split(' ')[0] + ' used ' + H.money(p.spend[0]) + ' of ' + H.money(cap) + ' this month.' },
        { k: 'cap', label: 'Budget a month', kind: 'num', unit: 'USD', req: true, val: cap, min: 0, max: 500 },
        { k: 'atLimit', label: 'When it is reached', kind: 'select', val: (H.S.b_plim || {})[p.id] || 'ask', opts: D.PLIMIT }
      ],
      done: function (v) { var o = {}; o[p.id] = Number(v.cap); var l = {}; l[p.id] = v.atLimit; H.put({ b_pcap: o, b_plim: l }); H.toast('The budget of ' + p.name + ' is ' + H.money(v.cap) + ' a month.'); } };
  };
  D.PLIMIT = [['ask', 'Their runs wait and the owner is asked'], ['stop', 'Their runs stop'], ['cheap', 'Cheaper model first, then stop']];
  // Everyone with a role. b_pflag keeps what a role form changed on top of the roles: answering cards, raising a level.
  D.peopleAll = function (S) { var gone = S.b_pgone || {}; var fl = S.b_pflag || {};
    return D.people.concat(S.b_people || []).filter(function (p) { return !gone[p.id]; }).map(function (p) { var f = fl[p.id]; if (!f) { return p; } var c = Object.assign({}, p);
      if (f.approver !== undefined) { c.approver = !!f.approver; }
      if (f.raise !== undefined) { c.may = p.may.filter(function (m) { return m.indexOf('Raise to level') !== 0; }).concat(f.raise !== '0' ? ['Raise to level ' + f.raise] : []); }
      return c; }); };
  D.personAny = function (id, S) { return D.peopleAll(S).filter(function (p) { return p.id === id; })[0] || D.person(id); };
  })();
