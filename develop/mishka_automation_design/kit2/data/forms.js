  // Forms that more than one page opens. Each returns a form definition for the shared form window.
  D.F = {};
  D.TEMPLATES = [['publish-url', 'Publish a post from a URL', 'Content'], ['moderate', 'Moderate comments', 'Content'], ['refund', 'Refund helper', 'Commerce'], ['fix-issue', 'Fix an issue with a coding agent', 'Engineering'], ['digest', 'Daily digest', 'Operations'], ['docs-answer', 'Answer from the docs', 'Support']];
  D.EVENTS = ['Blog: a post is published', 'Blog: a comment is created', 'Documents: a page is published', 'Shop: an order is paid', 'Users: a person signs up', 'Media: a file is uploaded'];
  D.F.newWorkflow = function (H, after) {
    return { title: 'New workflow', sub: 'It is saved as a draft. Nothing runs until you publish it.', icon: 'flow', w: 820, submit: 'Create the draft', busy: 'Creating…',
      note: 'A draft costs nothing. You can change every answer later in its settings.',
      tabs: ['Start', 'Basics', 'Trigger', 'Trust and budget', 'People'],
      fields: [
        { tab: 0, k: 'from', label: 'How do you want to start?', kind: 'cards', cols: 3, val: 'blank', opts: [['blank', 'Start empty', 'An empty canvas with one trigger.'], ['template', 'From a template', 'A ready workflow that you adjust.'], ['describe', 'Describe it', 'Write what you want. The assistant drafts the steps, and you review them.']] },
        { tab: 0, k: 'template', label: 'Template', kind: 'select', span: 2, val: 'publish-url', when: { k: 'from', is: 'template' }, opts: D.TEMPLATES.map(function (t) { return [t[0], t[1] + ' · ' + t[2]]; }), help: 'The template brings its steps, checks and an eval suite. Its setup asks only what it needs.' },
        { tab: 0, k: 'brief', label: 'What should it do?', kind: 'area', rows: 4, req: true, when: { k: 'from', is: 'describe' }, ph: 'When a customer writes that a parcel is late, look up the order, answer with the tracking link, and ask me before any refund.', help: 'One or two sentences are enough. The assistant asks back if something is unclear.' },
        { tab: 0, k: 'i0', kind: 'info', when: { k: 'from', is: 'blank' }, text: 'You get an empty canvas with the trigger you choose here. Add steps by dragging them from the library.' },
        { tab: 1, k: 'name', label: 'Name', kind: 'text', req: true, len: 60, span: 2, ph: 'Answer late parcel questions', help: 'Shown in lists, on cards and in the activity log.' },
        { tab: 1, k: 'desc', label: 'What it does, in one sentence', kind: 'area', rows: 2, len: 200, ph: 'Answers a customer who asks where a parcel is.' },
        { tab: 1, k: 'project', label: 'Project', kind: 'select', req: true, val: 'Content', opts: D.projects.map(function (p) { return p[0]; }), help: 'The project decides who may see, run and change it.' },
        { tab: 1, k: 'site', label: 'Site', kind: 'select', val: 'mishka.tools', opts: D.sites.map(function (s) { return s[1]; }), help: 'A workflow lives on one site. Only a master sees this field.' },
        { tab: 2, k: 'trigger', label: 'What starts it?', kind: 'cards', cols: 3, val: 'manual', opts: [['manual', 'By hand', 'Someone presses Run now.'], ['schedule', 'On a schedule', 'Every hour, every night, or a cron line.'], ['event', 'A CMS event', 'A post is published, an order is paid.'], ['webhook', 'A webhook', 'Another service calls an address of this site.'], ['chat', 'A chat message', 'Someone writes to a team of bots.'], ['signal', 'A signal', 'A connected service reports something, like a label on an issue.']] },
        { tab: 2, k: 'every', label: 'How often', kind: 'select', val: 'day', when: { k: 'trigger', is: 'schedule' }, opts: [['15', 'Every 15 minutes'], ['hour', 'Every hour'], ['day', 'Every day'], ['week', 'Every week'], ['cron', 'A cron line']] },
        { tab: 2, k: 'tz', label: 'Time zone', kind: 'select', val: 'Europe/Berlin', when: { k: 'trigger', is: 'schedule' }, opts: ['Europe/Berlin', 'UTC', 'America/New_York', 'Asia/Kolkata'] },
        { tab: 2, k: 'cron', label: 'Cron line', kind: 'text', span: 2, val: '0 2 * * *', when: { k: 'every', is: 'cron' }, help: 'Five fields: minute, hour, day, month, weekday. "0 2 * * *" is every night at 02:00.', check: function (v) { return String(v).trim().split(/\s+/).length === 5 ? '' : 'A cron line has five fields.'; } },
        { tab: 2, k: 'event', label: 'Which event', kind: 'select', span: 2, val: D.EVENTS[0], when: { k: 'trigger', is: 'event' }, opts: D.EVENTS, help: 'Events come from the CMS and from every installed plugin.' },
        { tab: 2, k: 'hookAuth', label: 'How we know the call is real', kind: 'select', span: 2, val: 'sig', when: { k: 'trigger', is: 'webhook' }, opts: [['sig', 'A signature in a header (recommended)'], ['secret', 'A secret in the address'], ['none', 'Nothing: anyone with the address can start it']] },
        { tab: 2, k: 'i2', kind: 'info', when: { k: 'trigger', is: 'webhook' }, text: 'The address and its secret are shown once after the draft is created. The secret is sealed and cannot be read again.' },
        { tab: 2, k: 'team', label: 'Which team of bots hears it', kind: 'select', span: 2, val: 'Newsroom', when: { k: 'trigger', is: 'chat' }, opts: ['Newsroom', 'Support desk', 'Release crew'], help: 'A message to this team that matches the workflow starts a run. A mention alone starts nothing.' },
        { tab: 2, k: 'conn', label: 'Connection', kind: 'select', val: 'GitHub', when: { k: 'trigger', is: 'signal' }, opts: ['GitHub', 'Help desk', 'CI', 'Warehouse API'] },
        { tab: 2, k: 'signal', label: 'Signal', kind: 'text', val: 'issue labeled: agent:fix', when: { k: 'trigger', is: 'signal' }, req: true },
        { tab: 2, k: 'i3', kind: 'info', when: { k: 'trigger', is: 'manual' }, text: 'It runs only when someone presses Run now, in the admin or from a chat.' },
        { tab: 3, k: 'level', label: 'How much may it do alone?', kind: 'level', val: 1, max: 2, help: 'A new workflow starts at level 1 or 2. It can ask for more after enough runs finish well.' },
        { tab: 3, k: 'budget', label: 'Budget a month', kind: 'num', unit: 'USD', req: true, val: 10, min: 1, max: 500, help: 'Model and tool spend. The site has $187.40 left this month.' },
        { tab: 3, k: 'runCap', label: 'At most, for one run', kind: 'num', unit: 'USD', val: 0.5, min: 0.01, max: 50, help: 'A run that would cost more stops and tells you.' },
        { tab: 3, k: 'atLimit', label: 'When the budget is reached', kind: 'select', span: 2, val: 'cheap', opts: [['cheap', 'Switch to the cheaper model first, then stop'], ['stop', 'Stop and tell me'], ['ask', 'Ask me with a card']] },
        { tab: 3, k: 'sandbox', label: 'Try it in the sandbox first', kind: 'toggle', val: true, note: 'The first run uses real input, and every outside action is only written down, not done.' },
        { tab: 4, k: 'owner', label: 'Who owns it', kind: 'select', val: 'lena', opts: D.people.filter(function (p) { return p.maker; }).map(function (p) { return [p.id, p.name + ' · ' + p.role]; }), help: 'The owner hears about failures and may change it.' },
        { tab: 4, k: 'notify', label: 'Tell the owner', kind: 'select', val: 'admin', opts: [['admin', 'In the admin'], ['mail', 'In the admin and by email'], ['chat', 'In the admin and in a chat']] },
        { tab: 4, k: 'answers', label: 'Who answers its cards', kind: 'multi', req: true, reqText: 'Pick at least one person. A card nobody may answer would wait forever.', val: ['lena'], opts: D.people.filter(function (p) { return p.approver; }).map(function (p) { return [p.id, p.name]; }), help: 'Any one of them can answer. The first answer counts.' },
        { tab: 4, k: 'expire', label: 'A card waits for at most', kind: 'select', val: '24', opts: [['1', '1 hour'], ['4', '4 hours'], ['24', '24 hours'], ['72', '3 days']], help: 'After that the run stops as "nobody answered".' },
        { tab: 4, k: 'onExpire', label: 'Then', kind: 'select', val: 'stop', opts: [['stop', 'Stop the run'], ['next', 'Ask the next person'], ['owner', 'Ask the owner']] }
      ],
      done: function (v) {
        var made = (H.S.made || []).concat([{ id: 'made-' + ((H.S.made || []).length + 1), name: v.name, project: v.project, owner: v.owner, level: v.level, trigger: v.trigger, desc: v.desc || '', from: v.from, budget: Number(v.budget) }]);
        H.put({ made: made, sel: { wf: made[made.length - 1].id } });
        H.toast('"' + v.name + '" was created as a draft.', { href: after || 'Workflow.dc.html', linkText: 'Open it' });
      } };
  };
  D.made = function (S) {
    return (S.made || []).map(function (m) {
      var TR = { manual: 'Started by hand', schedule: 'On a schedule', event: 'On a CMS event', webhook: 'On a webhook', chat: 'From a chat message', signal: 'On a signal' };
      return { id: m.id, name: m.name, project: m.project, owner: m.owner, level: m.level, state: 'draft', trig: { kind: m.trigger, text: TR[m.trigger], detail: TR[m.trigger], conn: '' }, steps: m.steps && m.steps.length ? m.steps : [{ name: 'Add the first step', kind: 'auto', note: '' }], done: 0, now: 'Never published', hist: 'nnnnnnnnnnnnnnnnnnnn', ok: 'n/a', cost: 'n/a', runsToday: 0, runsAll: 0, budget: [0, m.budget], version: 0, updated: 'just now', suite: null,
        desc: m.desc || 'A new draft. Open the builder to add its steps.', isNew: true,
        todo: [['Add at least one step', !!(m.steps && m.steps.length)], ['Give it a monthly budget', true], ['Someone answers its cards', true], ['Try it once in the sandbox', !!m.tried]] };
    });
  };
  D.wfAny = function (id, S) { var m = D.made(S).filter(function (w) { return w.id === id; })[0]; return m || D.wf(id); };
