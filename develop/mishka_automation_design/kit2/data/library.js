  // ===== Library, MCP hub and Knowledge: step types, tools, skills, servers, clients, memories and notes =====
  // 37 step types from 8 plugins, 62 tools on 6 servers (37 run alone, 19 ask first, 6 never), 18 skills, 6 clients, 5,882 notes.
  D.RISK = {
    flow: ['No side effect', '#cfcdc6', '#f2f1ec', '#5c5a54'], read: ['Read', '#1f9d6b', '#edf7f1', '#177a53'], change: ['Change it can undo', '#5a7be0', '#eef1fb', '#3d55b8'],
    outside: ['Outside action', '#6d69e6', '#f2f1fc', '#4f4bcc'], risky: ['Always a person', '#c8546d', '#fbeef1', '#a23a52'], missing: ['Missing step type', '#c8546d', '#fbeef1', '#a23a52']
  };
  D.POLICY = [['Runs alone', '#edf7f1', '#177a53', 'It runs without asking. The call is still logged.'], ['Asks first', '#fdf3dc', '#8a5a00', 'A person gets a decision card before each call. At level 3 and above it asks only when unsure.'], ['Never', '#fbeef1', '#a23a52', 'It cannot be called on this site, by anyone.']];
  D.TONE = { l: ['#eeedfb', '#4f4bcc'], g: ['#e9f6ef', '#177a53'], b: ['#eef1fb', '#3d55b8'], a: ['#fbf0e3', '#8a5a00'], r: ['#fbeef1', '#a23a52'], n: ['#f2f1ec', '#5c5a54'] };
  D.slug = function (s) { return String(s || '').toLowerCase().replace(/[^a-z0-9.]+/g, '-').replace(/^-|-$/g, ''); };
  D.spark = function (seed, n, lo, step) { var o = []; var s = seed || 7; for (var i = 0; i < n; i++) { s = (s * 48271) % 2147483647; o.push(lo + (s % 9) * step); } return o; };

  // ---- step types
  D.STEPGROUPS = [
    ['Flow', 'engine', 'flow', 'n', 'mishka_automation', [
      ['flow.branch', 'Branch', 'flow', 'None', 'Condition,Then,Otherwise', '{ taken: "then" }', 611, 'Sends the run down one path, by a condition on the data so far.'],
      ['flow.loop', 'Loop', 'flow', 'None', 'Over which list,Cap,On error', '{ items_done: 12 }', 204, 'Repeats a group for each item. Every loop has a cap.'],
      ['flow.wait', 'Wait', 'flow', 'None', 'For how long,Or until', '{ woke_by: "timer" }', 148, 'Parks the run without holding a process, until a time or an event.'],
      ['flow.fan_out', 'Fan out', 'flow', 'None', 'Branches,At once', '{ started: 3 }', 97, 'Starts several branches together.'],
      ['flow.join', 'Join', 'flow', 'None', 'Wait for,If one fails', '{ results: [...] }', 97, 'Collects the branches of a fan-out before going on.'],
      ['flow.subflow', 'Subflow', 'flow', 'None', 'Which workflow,Input', '{ run_id, output }', 63, 'Runs another workflow as one step.'],
      ['flow.log', 'Log', 'flow', 'None', 'Message', '{ }', 312, 'Writes a line to the run journal.'],
      ['human.decision', 'Ask a person', 'flow', 'None', 'Who may answer,Expires after,If it expires', '{ answer, by, reason }', 488, 'Stops the run on a decision card until a person answers.']]],
    ['Core', '3 steps', 'grid', 'n', 'mishka_automation', [
      ['http.request', 'HTTP request', 'outside', 'HTTP key', 'Method,Address,Body', '{ status, body }', 176, 'Calls an address and returns the answer.'],
      ['data.transform', 'Transform', 'flow', 'None', 'Pick,Rename,Template', '{ ...fields }', 402, 'Picks, renames and reshapes data between steps.'],
      ['script.lua', 'Script', 'flow', 'None', 'Code,Time limit,Memory limit', '{ result }', 41, 'Runs a small Lua script in a sandbox with a time and a memory limit.']]],
    ['Messages', '7 steps', 'chat', 'b', 'mishka_automation', [
      ['cms.send_email', 'Send an email', 'outside', 'None', 'To,Subject,Text', '{ sent: 1 }', 131, 'Sends one email through the site\'s mailer.'],
      ['cms.notify', 'Notify people', 'change', 'None', 'Who,Message', '{ notified: 3 }', 220, 'Sends a notice inside the CMS admin.'],
      ['telegram.send', 'Telegram message', 'outside', 'Telegram bot', 'Chat,Message', '{ message_id }', 19, 'Sends a message to a chat the bot belongs to.', 'mishka_automation_channels'],
      ['slack.send', 'Slack message', 'outside', 'Slack workspace', 'Channel,Message', '{ ts }', 14, 'Posts to a Slack channel.', 'mishka_automation_channels'],
      ['discord.send', 'Discord message', 'outside', 'Discord bot', 'Channel,Message', '{ message_id }', 0, 'Posts to a Discord channel.', 'mishka_automation_channels'],
      ['github.comment', 'GitHub comment', 'outside', 'GitHub', 'Issue or pull request,Body', '{ comment_id }', 26, 'Comments on an issue or a pull request.', 'mishka_automation_channels'],
      ['x.send_dm', 'X direct message', 'missing', 'Not installed', 'Plugin not installed', 'nothing', 1, 'Missing step type. Its plugin is not installed, so a workflow that uses it cannot be published. Nothing crashes.']]],
    ['CMS', '6 steps', 'doc', 'a', 'mishka_automation_mcp', [
      ['blog.create_post', 'Create a post', 'change', 'None', 'Title,Body,Site', '{ post_id, slug }', 96, 'Saves a draft post in Mishka Blog.'],
      ['blog.publish_post', 'Publish a post', 'outside', 'None', 'Post,When', '{ url }', 88, 'Makes a post public. A public change, so it asks below level 3.'],
      ['media.upload', 'Upload media', 'change', 'None', 'File,Folder', '{ media_id, url }', 54, 'Adds a file to the media library.'],
      ['pages.update', 'Update a page', 'change', 'None', 'Page,Fields', '{ version }', 37, 'Changes a runtime page and keeps the old version.'],
      ['document.create_page', 'Create a doc page', 'change', 'None', 'Product,Version,Body', '{ page_id }', 22, 'Adds a page to Mishka Documents.'],
      ['cms.search', 'Search the site', 'read', 'None', 'Query,Kinds', '{ hits: [...] }', 131, 'Finds posts, pages and docs on this site.']]],
    ['AI', '5 steps', 'spark', 'l', 'mishka_automation_ai', [
      ['ai.generate', 'Generate', 'read', 'Model key', 'Model,Prompt,Skills', '{ text, usage }', 274, 'One model call that writes text.'],
      ['ai.extract', 'Extract', 'read', 'Model key', 'Model,Schema,From', '{ ...typed fields }', 189, 'Pulls typed fields out of text, checked against a schema.'],
      ['ai.classify', 'Classify', 'read', 'Model key', 'Model,Labels,From', '{ label, confidence }', 166, 'Sorts an input into one of your labels, with a confidence.'],
      ['ai.agent', 'Agent', 'outside', 'Model key', 'Model and effort,Tools and their policy,Skills,Rounds cap', '{ result, tool_calls, usage }', 143, 'A tool loop over the tools you pick. It stops on a decision card when a tool asks first, and at its cap on rounds.'],
      ['ai.compare', 'Compare', 'read', 'Model key', 'Models,Judge,Rubric', '{ winner, scores }', 18, 'Two or three models answer and a judge on another model picks.']]],
    ['Knowledge', '2 steps', 'book', 'g', 'mishka_automation_knowledge', [
      ['knowledge.save', 'Save a note', 'change', 'None', 'Text or link,Tags,Scope', '{ note_id }', 82, 'Keeps a summary, tags and the source for later runs.'],
      ['knowledge.search', 'Search notes', 'read', 'None', 'Query,Widest scope', '{ notes: [...] }', 138, 'Finds notes by meaning, from the narrowest scope outward.']]],
    ['Coding', '4 steps', 'git', 'b', 'mishka_automation_coding', [
      ['agent.session', 'Coding agent', 'outside', 'Runner', 'Agent,Repository,Task,Fix rounds', '{ branch, diff, evidence }', 19, 'Runs Claude Code, Codex or OpenCode in a sandbox on its own branch.'],
      ['git.branch', 'Branch per run', 'change', 'GitHub', 'Repository,From', '{ branch }', 19, 'Creates the run its own branch.'],
      ['github.pull_request', 'Pull request', 'outside', 'GitHub', 'Branch,Title,Draft', '{ number, url }', 17, 'Opens a pull request. An outside action, so it asks below level 3.'],
      ['deploy.check', 'Post-deploy check', 'read', 'HTTP key', 'Address,Expect', '{ ok, findings }', 8, 'Checks the live site after a deploy and reports back as a signal.']]],
    ['Checks', '2 steps', 'beaker', 'a', 'mishka_automation_checks', [
      ['check.gate', 'Gate', 'flow', 'None', 'Pack,Profile,Fix rounds', '{ passed, findings }', 203, 'Runs a check pack and blocks on new findings only.'],
      ['eval.run', 'Run evals', 'read', 'Model key', 'Eval set,Prompt version', '{ score, cases }', 12, 'Scores a prompt version on cases built from past runs.']]]
  ];
  D.stepTypes = [];
  D.STEPGROUPS.forEach(function (g) { g[5].forEach(function (t) {
    D.stepTypes.push({ key: t[0], title: t[1], risk: t[2], conn: t[3], ins: t[4].split(','), out: t[5], used: t[6], desc: t[7], group: g[0], gicon: g[2], tone: g[3], plugin: t[2] === 'missing' ? 'mishka_automation_x' : (t[8] || g[4]), missing: t[2] === 'missing', known: true }); }); });
  D.stepType = function (key) {
    var k = String(key || 'ai.agent'); var hit = D.stepTypes.filter(function (t) { return t.key === k || D.slug(t.title) === D.slug(k); })[0];
    if (hit) { return hit; }
    var name = k.split('.').pop().replace(/[_-]+/g, ' ');
    return { key: k, title: name.charAt(0).toUpperCase() + name.slice(1), risk: 'change', conn: 'None', ins: ['Input', 'Output name', 'On error'], out: '{ result }', used: 3, desc: 'A step type added by a plugin. It takes the output of the step before it and hands its own result to the next one.', group: 'Plugins', gicon: 'plug', tone: 'n', plugin: 'a plugin of this site', missing: false, known: false };
  };

  // ---- servers behind the hub
  D.SERVERS = [
    { id: 'cms', name: 'Mishka CMS', addr: 'this site · actions declared as tools', kind: 'Inside', side: 'in', auth: 'Your account', seed: 3, p95: '38 ms', health: 'ok', icon: 'doc', tone: 'a', by: 'part of the CMS', group: 'Content tools', prefix: 'blog. media. pages. cms. users. and more', transport: 'In process', signed: 'everyone with an account' },
    { id: 'automation', name: 'Mishka Automation', addr: 'workflows, runs, tasks', kind: 'Inside', side: 'in', auth: 'Your account', seed: 17, p95: '21 ms', health: 'ok', icon: 'flow', tone: 'l', by: 'part of Automation', group: 'Dev tools', prefix: 'workflows. runs. tasks. repo. tests.', transport: 'In process', signed: 'everyone with an account' },
    { id: 'github', name: 'GitHub', addr: 'api.githubcopilot.com/mcp', kind: 'Outside', side: 'out', auth: 'OAuth, per user', seed: 31, p95: '310 ms', health: 'ok', icon: 'git', tone: 'b', by: 'Oscar Ribeiro', group: 'Dev tools', prefix: 'github.', transport: 'Streamable HTTP', signed: '7 people, 1 bot' },
    { id: 'linear', name: 'Linear', addr: 'mcp.linear.app', kind: 'Outside', side: 'out', auth: 'OAuth, per user', seed: 43, p95: '280 ms', health: 'ok', icon: 'list', tone: 'b', by: 'Oscar Ribeiro', group: 'Dev tools', prefix: 'linear.', transport: 'Streamable HTTP', signed: '4 people' },
    { id: 'shop', name: 'Internal shop API', addr: 'orders, refunds and the help desk · OpenAPI wrapped as tools', kind: 'Wrapped', side: 'out', auth: 'Shared key', seed: 59, p95: '1.4 s', health: 'slow', icon: 'coin', tone: 'a', by: 'Sara Nilsson', group: 'Commerce tools', prefix: 'shop. helpdesk.', transport: 'OpenAPI over HTTPS', signed: 'one shared key, sealed' },
    { id: 'files', name: 'Local file search', addr: 'bridge on the build machine', kind: 'Bridge', side: 'out', auth: 'Access key', seed: 67, p95: '90 ms', health: 'down', icon: 'folder', tone: 'n', by: 'Ben Okafor', group: 'Dev tools', prefix: 'files.', transport: 'A local program behind a bridge', signed: 'one access key' }
  ];
  D.server = function (id) {
    var k = D.slug(id || 'github'); var hit = D.SERVERS.filter(function (s) { return s.id === k || D.slug(s.name) === k; })[0];
    if (hit) { return hit; }
    var name = String(id);
    return { id: k, name: name, addr: 'mcp.' + k.replace(/[^a-z0-9]+/g, '') + '.example/mcp', kind: 'Outside', side: 'out', auth: 'OAuth, per user', seed: 5 + name.length * 13, p95: '240 ms', health: 'ok', icon: 'server', tone: 'n', by: 'Oscar Ribeiro', group: 'Dev tools', prefix: k.split('-')[0] + '.', transport: 'Streamable HTTP', signed: '2 people', made: true };
  };

  // ---- tools: [name, what it does, server, from, risk, default policy, locked, steps, bots, calls today, takes, gives, undo, permission]
  var TL = [
    ['blog.create_post', 'Save a draft post in Mishka Blog', 'cms', 'Mishka Blog', 'change', 0, 0, 96, 3, 212, 'title, body, site', 'post_id, slug', 'Yes: delete the draft', 'Blog · write'],
    ['blog.publish', 'Make a post public', 'cms', 'Mishka Blog', 'outside', 1, 0, 88, 1, 38, 'post (id), when (now or a date)', 'url of the public post', 'Yes: unpublish and restore', 'Blog · publish'],
    ['blog.read_posts', 'List and read posts', 'cms', 'Mishka Blog', 'read', 0, 0, 61, 4, 400, 'filter, page', 'posts with title, state and url', 'Nothing to undo', 'Blog · read'],
    ['blog.read_comment', 'Read one comment with its post', 'cms', 'Mishka Blog', 'read', 0, 0, 4, 1, 310, 'comment (id)', 'text, author, post', 'Nothing to undo', 'Blog · read'],
    ['blog.publish_comment', 'Make a held comment public', 'cms', 'Mishka Blog', 'outside', 1, 0, 4, 1, 298, 'comment (id)', 'url of the comment', 'Yes: hold it again', 'Blog · moderate'],
    ['blog.hold_comment', 'Hold a comment for an editor', 'cms', 'Mishka Blog', 'change', 0, 0, 4, 1, 12, 'comment (id), reason', 'state: held', 'Yes: publish it', 'Blog · moderate'],
    ['media.upload', 'Add a file to the media library', 'cms', 'Mishka CMS', 'change', 0, 0, 54, 2, 96, 'file, folder', 'media_id, url', 'Yes: delete the file', 'Media · upload'],
    ['media.pick_image', 'Find a fitting image in the library', 'cms', 'Mishka CMS', 'read', 0, 0, 31, 2, 44, 'what the image should show', 'media_id, url, alt text', 'Nothing to undo', 'Media · read'],
    ['pages.read', 'Read a runtime page', 'cms', 'Mishka CMS', 'read', 0, 0, 44, 3, 201, 'page (path or id)', 'title, body, version', 'Nothing to undo', 'Pages · read'],
    ['pages.update', 'Change a runtime page and keep the old version', 'cms', 'Mishka CMS', 'change', 1, 0, 37, 1, 9, 'page, fields', 'new version number', 'Yes: restore the old version', 'Pages · write'],
    ['document.read_page', 'Read a page of Mishka Documents', 'cms', 'Mishka Documents', 'read', 0, 0, 29, 3, 188, 'product, version, page', 'title, body', 'Nothing to undo', 'Documents · read'],
    ['document.create_page', 'Add a page to Mishka Documents', 'cms', 'Mishka Documents', 'change', 1, 0, 22, 1, 6, 'product, version, body', 'page_id', 'Yes: delete the page', 'Documents · write'],
    ['cms.search', 'Find posts, pages and docs on this site', 'cms', 'Mishka CMS', 'read', 0, 0, 131, 9, 296, 'query, kinds', 'hits with title and url', 'Nothing to undo', 'Signed in'],
    ['cms.notify', 'Send a notice inside the admin', 'cms', 'Mishka CMS', 'change', 0, 0, 220, 6, 174, 'who, message', 'how many were told', 'No: a notice cannot be taken back', 'Signed in'],
    ['users.read', 'Read the public profile of a user', 'cms', 'Mishka CMS', 'read', 0, 0, 18, 2, 73, 'user (id or email)', 'name, role, language', 'Nothing to undo', 'Users · read'],
    ['users.delete', 'Delete a user of this site', 'cms', 'Mishka CMS', 'risky', 2, 1, 0, 0, 0, 'user (id)', 'nothing', 'No', 'Users · delete'],
    ['users.update_role', 'Change the role of a user', 'cms', 'Mishka CMS', 'risky', 2, 1, 0, 0, 0, 'user (id), role', 'the new role', 'Yes, by a person', 'Permissions · write'],
    ['settings.update', 'Change a setting of the site', 'cms', 'Mishka CMS', 'risky', 2, 1, 0, 0, 0, 'key, value', 'the old value', 'Yes, by a person', 'Settings · write'],
    ['knowledge.search', 'Find notes by meaning, inside the scope of the caller', 'cms', 'Knowledge', 'read', 0, 0, 138, 9, 412, 'query, widest scope', 'notes with a score', 'Nothing to undo', 'Signed in'],
    ['knowledge.save', 'Keep a note for later runs', 'cms', 'Knowledge', 'change', 0, 0, 82, 5, 43, 'text or link, tags, scope', 'note_id', 'Yes: mark it old', 'Knowledge · write'],
    ['web.fetch', 'Fetch a public page and return its text', 'cms', 'Core', 'read', 0, 0, 176, 4, 165, 'address', 'title, text, links', 'Nothing to undo', 'Signed in'],
    ['chat.reply', 'Answer in the chat that asked', 'cms', 'Channels', 'outside', 0, 0, 23, 12, 131, 'message', 'message_id', 'Yes: delete the message', 'Bots · reply'],
    ['telegram.send_message', 'Send a message to a chat the bot belongs to', 'cms', 'Channels', 'outside', 1, 0, 19, 4, 143, 'chat, message', 'message_id', 'Yes: delete the message', 'Bots · post'],
    ['slack.send_message', 'Post to a Slack channel', 'cms', 'Channels', 'outside', 1, 0, 14, 3, 58, 'channel, message', 'ts', 'Yes: delete the message', 'Bots · post'],
    ['workflows.list', 'Every workflow you may see, with its state and level', 'automation', 'Automation', 'read', 0, 0, 0, 2, 84, 'filter', 'workflows', 'Nothing to undo', 'Open Automation'],
    ['workflows.read', 'Its groups, steps, prompts, tools and versions', 'automation', 'Automation', 'read', 0, 0, 0, 2, 62, 'workflow (id)', 'the whole workflow', 'Nothing to undo', 'Open Automation'],
    ['workflows.draft', 'Create or edit a draft. It stays a draft', 'automation', 'Automation', 'change', 0, 0, 0, 2, 17, 'workflow, changes', 'draft version', 'Yes: discard the draft', 'A project role that may edit'],
    ['workflows.dry_run', 'Try a draft with no outside action', 'automation', 'Automation', 'read', 0, 0, 0, 2, 9, 'workflow, input', 'run_id of the sandbox run', 'Nothing to undo', 'A project role that may run'],
    ['runs.read', 'A run with its steps and its journal', 'automation', 'Automation', 'read', 0, 0, 0, 3, 56, 'run (id)', 'steps, inputs, outputs', 'Nothing to undo', 'Open Automation'],
    ['runs.start', 'Start a run, as you', 'automation', 'Automation', 'outside', 1, 0, 0, 2, 14, 'workflow, input', 'run_id', 'Yes: cancel the run', 'A project role that may run'],
    ['tasks.list', 'Steps that wait for your agent', 'automation', 'Automation', 'read', 0, 0, 0, 2, 31, 'nothing', 'tasks', 'Nothing to undo', 'A paired machine'],
    ['tasks.claim', 'Take one: its prompt, inputs and tools', 'automation', 'Automation', 'change', 0, 0, 0, 2, 12, 'task (id)', 'prompt, inputs, tools', 'Yes: give it back', 'A paired machine'],
    ['tasks.submit', 'Hand the result back. The server checks it', 'automation', 'Automation', 'change', 0, 0, 0, 2, 11, 'task (id), result', 'checks passed or not', 'No', 'A paired machine'],
    ['repo.search', 'Search the code of a repository', 'automation', 'Coding', 'read', 0, 0, 19, 1, 41, 'repository, query', 'files and lines', 'Nothing to undo', 'Coding · read'],
    ['repo.write_branch', 'Write files on the branch of the run', 'automation', 'Coding', 'change', 0, 0, 19, 1, 13, 'branch, files', 'commit', 'Yes: the branch is thrown away', 'Coding · write'],
    ['tests.run', 'Run the tests of a repository in the sandbox', 'automation', 'Coding', 'read', 0, 0, 19, 1, 8, 'repository, branch', 'passed, failed, output', 'Nothing to undo', 'Coding · read'],
    ['github.read_issue', 'Read one issue with its comments', 'github', 'GitHub server', 'read', 0, 0, 26, 1, 34, 'repository, number', 'title, body, comments', 'Nothing to undo', 'A GitHub sign-in'],
    ['github.list_issues', 'Open issues of a repository', 'github', 'GitHub server', 'read', 0, 0, 12, 1, 48, 'repository, labels', 'issues', 'Nothing to undo', 'A GitHub sign-in'],
    ['github.read_file', 'One file at a branch', 'github', 'GitHub server', 'read', 0, 0, 21, 1, 36, 'repository, path, branch', 'the file', 'Nothing to undo', 'A GitHub sign-in'],
    ['github.search_code', 'Search the code on GitHub', 'github', 'GitHub server', 'read', 0, 0, 9, 1, 11, 'query', 'files and lines', 'Nothing to undo', 'A GitHub sign-in'],
    ['github.read_pull_request', 'Read a pull request with its diff', 'github', 'GitHub server', 'read', 0, 0, 8, 1, 9, 'repository, number', 'title, diff, checks', 'Nothing to undo', 'A GitHub sign-in'],
    ['github.comment', 'Comment on an issue or a pull request', 'github', 'GitHub server', 'outside', 1, 0, 26, 1, 7, 'issue or pull request, body', 'comment_id', 'Yes: delete the comment', 'A GitHub sign-in'],
    ['github.add_label', 'Add a label to an issue', 'github', 'GitHub server', 'outside', 1, 0, 6, 0, 3, 'issue, label', 'labels', 'Yes: remove the label', 'A GitHub sign-in'],
    ['github.create_issue', 'Open an issue', 'github', 'GitHub server', 'outside', 1, 0, 11, 1, 2, 'repository, title, body', 'number, url', 'Yes: close the issue', 'A GitHub sign-in'],
    ['github.open_pull_request', 'Open a pull request', 'github', 'GitHub server', 'outside', 1, 0, 17, 1, 9, 'repository, branch, title', 'number, url', 'Yes: close it', 'A GitHub sign-in'],
    ['github.delete_branch', 'Delete a branch', 'github', 'GitHub server', 'risky', 2, 0, 0, 0, 0, 'repository, branch', 'nothing', 'No', 'A GitHub sign-in'],
    ['github.merge_pull_request', 'Merge into the main branch', 'github', 'GitHub server', 'risky', 2, 1, 0, 0, 0, 'repository, number', 'commit', 'No', 'A GitHub sign-in'],
    ['linear.list_issues', 'Issues of a team', 'linear', 'Linear server', 'read', 0, 0, 5, 1, 12, 'team, state', 'issues', 'Nothing to undo', 'A Linear sign-in'],
    ['linear.read_issue', 'Read one issue', 'linear', 'Linear server', 'read', 0, 0, 5, 1, 9, 'issue (id)', 'title, body, state', 'Nothing to undo', 'A Linear sign-in'],
    ['linear.create_issue', 'Open an issue', 'linear', 'Linear server', 'outside', 1, 0, 4, 1, 2, 'team, title, body', 'issue_id, url', 'Yes: archive it', 'A Linear sign-in'],
    ['linear.update_issue', 'Change the state or the owner of an issue', 'linear', 'Linear server', 'outside', 1, 0, 3, 0, 3, 'issue, fields', 'the issue', 'Yes: change it back', 'A Linear sign-in'],
    ['linear.comment', 'Comment on an issue', 'linear', 'Linear server', 'outside', 1, 0, 2, 0, 1, 'issue, body', 'comment_id', 'Yes: delete it', 'A Linear sign-in'],
    ['linear.delete_issue', 'Delete an issue', 'linear', 'Linear server', 'risky', 2, 0, 0, 0, 0, 'issue (id)', 'nothing', 'No', 'A Linear sign-in'],
    ['shop.find_order', 'Find an order by its number or its customer', 'shop', 'Shop API', 'read', 0, 0, 6, 1, 18, 'order number or email', 'order with items and state', 'Nothing to undo', 'Commerce · read'],
    ['shop.list_orders', 'List the orders of a day', 'shop', 'Shop API', 'read', 0, 0, 3, 0, 6, 'day, state', 'orders', 'Nothing to undo', 'Commerce · read'],
    ['shop.read_invoice', 'Read the invoice of an order', 'shop', 'Shop API', 'read', 1, 0, 2, 0, 2, 'order', 'invoice with address', 'Nothing to undo', 'Commerce · invoices'],
    ['shop.update_order', 'Change the address or the note of an order', 'shop', 'Shop API', 'change', 1, 0, 2, 0, 1, 'order, fields', 'the order', 'Yes: change it back', 'Commerce · write'],
    ['shop.refund', 'Send money back for an order', 'shop', 'Shop API', 'risky', 1, 1, 2, 1, 3, 'order, amount, reason', 'refund_id', 'No: money has moved', 'Commerce · refunds'],
    ['helpdesk.read_ticket', 'Read a ticket with its messages', 'shop', 'Shop API', 'read', 0, 0, 5, 1, 9, 'ticket (id)', 'messages, customer, order', 'Nothing to undo', 'Support · read'],
    ['helpdesk.reply', 'Answer the customer on a ticket', 'shop', 'Shop API', 'outside', 1, 0, 5, 1, 7, 'ticket, message', 'message_id', 'No: the customer has it', 'Support · reply'],
    ['files.search', 'Search the files of the build machine', 'files', 'File bridge', 'read', 0, 0, 2, 0, 14, 'query, folder', 'files and lines', 'Nothing to undo', 'The access key'],
    ['files.read', 'Read one file of the build machine', 'files', 'File bridge', 'read', 1, 0, 2, 0, 5, 'path', 'the file', 'Nothing to undo', 'The access key']
  ];
  D.TOOLS = TL.map(function (t, i) { return { i: i, name: t[0], desc: t[1], server: t[2], from: t[3], risk: t[4], pol: t[5], locked: !!t[6], steps: t[7], bots: t[8], calls: t[9], takes: t[10], gives: t[11], undo: t[12], perm: t[13], known: true }; });
  D.tool = function (name) {
    var k = String(name || 'blog.publish'); var hit = D.TOOLS.filter(function (t) { return t.name === k; })[0];
    if (hit) { return hit; }
    var alias = { 'blog.publish_post': 'blog.publish', 'github.create_pull_request': 'github.open_pull_request', 'billing.refund': 'shop.refund', 'github.pull_request': 'github.open_pull_request' }[k];
    if (alias) { return D.tool(alias); }
    var pre = k.split('.')[0]; var verb = (k.split('.')[1] || k).split('_')[0];
    var risk = /^(read|find|search|list|fetch|get|pick|check|compare)$/.test(verb) ? 'read' : (/^(refund|delete|merge|pay|remove)$/.test(verb) ? 'risky' : (/^(publish|send|reply|open|post|answer|share|comment)$/.test(verb) ? 'outside' : 'change'));
    var srv = { blog: 'cms', media: 'cms', pages: 'cms', cms: 'cms', users: 'cms', document: 'cms', knowledge: 'cms', web: 'cms', chat: 'cms', telegram: 'cms', slack: 'cms', workflows: 'automation', runs: 'automation', tasks: 'automation', repo: 'automation', tests: 'automation', github: 'github', linear: 'linear', shop: 'shop', helpdesk: 'shop', files: 'files' }[pre] || 'cms';
    var words = (k.split('.')[1] || k).replace(/_/g, ' ');
    return { i: -1, name: k, desc: words.charAt(0).toUpperCase() + words.slice(1), server: srv, from: 'A plugin of this site', risk: risk, pol: risk === 'read' || risk === 'change' ? 0 : (risk === 'risky' ? 2 : 1), locked: risk === 'risky', steps: 2, bots: 0, calls: 4 + k.length % 9, takes: 'the input of the step', gives: 'the result of the call', undo: risk === 'read' ? 'Nothing to undo' : (risk === 'risky' ? 'No' : 'Yes'), perm: 'Set by its plugin', known: false };
  };
  D.toolsOf = function (serverId) { return D.TOOLS.filter(function (t) { return t.server === serverId; }); };
  D.polOf = function (t, S) { var o = (S.toolPol || {})[t.name]; return o === undefined || o === null ? t.pol : o; };
  D.toolOff = function (t, S) { return !!(S.toolOff || {})[t.name]; };
  D.usedText = function (t) { return (t.steps ? t.steps + (t.steps === 1 ? ' step' : ' steps') : (t.bots ? 'agents over the hub' : 'nobody')) + (t.bots && t.steps ? ' · ' + t.bots + (t.bots === 1 ? ' bot' : ' bots') : ''); };
  D.toolUsers = function (t) {
    var rows = [];
    D.workflows.forEach(function (w) { var u = D.uses(w); if (u.tools.indexOf(t.name) >= 0) {
      var st = w.steps.filter(function (s) { return s.kind === 'tool' || s.kind === 'ai' || s.kind === 'agent'; }); var step = st[(t.name.length + w.name.length) % Math.max(1, st.length)] || w.steps[0];
      rows.push({ what: step.name, where: w.name, kind: 'Workflow', wf: w.id, calls: Math.max(1, Math.round(t.calls / 6)), pol: w.level <= 1 && t.risk !== 'read' ? 1 : D.TOOLS.indexOf(t) >= 0 ? t.pol : 1 }); } });
    var BOTS = { 'blog.publish': ['Editor bot', 'Newsroom', 'newsroom'], 'blog.create_post': ['Editor bot', 'Newsroom', 'newsroom'], 'chat.reply': ['Support triage', 'Support desk', 'support'], 'knowledge.search': ['Docs answerer', 'Support desk', 'support'], 'github.open_pull_request': ['Release watcher', 'Release crew', 'release'], 'shop.refund': ['Support triage', 'Support desk', 'support'], 'telegram.send_message': ['Editor bot', 'Newsroom', 'newsroom'], 'cms.search': ['Docs answerer', 'Support desk', 'support'] }[t.name];
    if (BOTS) { rows.push({ what: BOTS[0], where: BOTS[1], kind: 'Bot', bot: BOTS[0], team: BOTS[2], calls: Math.max(1, Math.round(t.calls / 5)), pol: t.risk === 'read' ? 0 : 1 }); }
    return rows;
  };

  // ---- skills: [id, title, category, files, tokens, loads when, share of runs, where, steps, bots, tone, version, updated, by, what it says]
  var SK = [
    ['mishka-blog-style', 'House style', 'Writing', 3, 1240, 'A step writes or edits a post for the Mishka blog.', 64, 'Content runs', 14, 2, 'a', 4, '2 Nov', 'lena', 'Short sentences, active voice, no sales words, name the whole stack.'],
    ['humanizer', 'Humanizer', 'Writing', 1, 2100, 'A draft is ready and must not read as machine-written.', 58, 'Content runs', 22, 3, 'l', 7, '28 Oct', 'lena', 'Cut filler, vary the rhythm, keep the voice of the author.'],
    ['brand-voice', 'Brand voice', 'Writing', 2, 640, 'Text names a product, a tagline or a claim about Mishka.', 31, 'Content runs', 9, 1, 'g', 2, '14 Oct', 'jonas', 'Product names as they are written. No claim without a source.'],
    ['seo-title-and-description', 'SEO title and description', 'Writing', 2, 480, 'A post or a page needs its title tag and meta description.', 44, 'Content runs', 12, 1, 'b', 3, '21 Oct', 'lena', 'A title under 60 characters, a description under 160, one plain sentence.'],
    ['release-notes', 'Release notes', 'Writing', 2, 720, 'A step writes a changelog entry or release notes.', 8, 'Engineering runs', 4, 0, 'n', 2, '9 Oct', 'oscar', 'One line per change, grouped by kind, with the issue number.'],
    ['newsletter-tone', 'Newsletter tone', 'Writing', 1, 390, 'A step writes an email to the people who signed up.', 5, 'Marketing runs', 3, 0, 'a', 1, '30 Sep', 'jonas', 'Friendly and short. One thank you is enough.'],
    ['translate-keep-terms', 'Translate and keep the terms', 'Writing', 3, 880, 'A step translates a page of the site or the docs.', 3, 'Content runs', 2, 1, 'g', 1, '8 Nov', 'mina', 'Product terms stay in English. The glossary decides.'],
    ['elixir-review', 'Elixir review', 'Engineering', 5, 3300, 'An agent reviews or changes Elixir code in a Mishka repository.', 72, 'Coding runs', 6, 1, 'b', 6, '5 Nov', 'oscar', 'Ash first, pattern matching, docs not comments, tests for behaviour.'],
    ['reproduce-first', 'Reproduce first', 'Engineering', 1, 380, 'A task is a bug. The failing test comes before the fix.', 88, 'bug runs', 11, 0, 'r', 2, '12 Oct', 'oscar', 'Write the failing test, see it fail, then fix.'],
    ['write-a-small-fix', 'Write a small fix', 'Engineering', 2, 610, 'A plan names one small change in one place.', 61, 'Coding runs', 8, 1, 'l', 3, '1 Nov', 'oscar', 'The smallest change that makes the test pass. No refactor on the way.'],
    ['read-a-stack-trace', 'Read a stack trace', 'Engineering', 1, 420, 'An input holds an error with a stack trace.', 37, 'Coding runs', 7, 1, 'n', 1, '18 Sep', 'ben', 'Find the first line of our own code. Name the file and the function.'],
    ['ash-resource-patterns', 'Ash resource patterns', 'Engineering', 4, 2700, 'An agent adds or changes an Ash resource.', 19, 'Coding runs', 3, 0, 'b', 2, '25 Oct', 'oscar', 'Actions, policies, identities and tenancy the way core does them.'],
    ['site-audit', 'Site audit', 'Engineering', 4, 1900, 'A run crawls a site for broken links, slow pages or missing meta.', 9, 'all runs', 3, 1, 'b', 2, '3 Oct', 'jonas', 'What to check on a page, and how to report a finding.'],
    ['refund-policy', 'Refund policy', 'Support', 2, 520, 'A customer asks about a refund, a return or a cancelled order.', 12, 'Support runs', 2, 1, 'n', 3, '20 Oct', 'sara', 'Within 30 days in full. Above $100 a person decides.'],
    ['answer-from-the-docs', 'Answer from the docs', 'Support', 2, 760, 'A question can be answered by a page of the docs.', 41, 'Support runs', 5, 2, 'g', 4, '6 Nov', 'tara', 'Quote the page, link it, and say when the docs do not cover it.'],
    ['site-rules-for-comments', 'Site rules for comments', 'Support', 1, 340, 'A comment on a post is checked before it is shown.', 96, 'moderation runs', 1, 0, 'a', 5, '4 Nov', 'lena', 'No insults, no ads, no private data. A doubtful one is held.'],
    ['escalate-politely', 'Escalate politely', 'Support', 1, 280, 'A bot cannot help and hands the person to a human.', 7, 'Support runs', 2, 2, 'r', 1, '11 Oct', 'tara', 'Say what was tried, who takes over and when.'],
    ['order-lookup', 'Order lookup', 'Support', 2, 450, 'A customer asks where an order is.', 16, 'Support runs', 3, 1, 'b', 2, '16 Oct', 'sara', 'Ask for the number or the email. Never show another person an order.']
  ];
  D.SKILLS = SK.map(function (s) { return { id: s[0], title: s[1], cat: s[2], files: s[3], tokens: s[4], when: s[5], pct: s[6], where: s[7], steps: s[8], bots: s[9], tone: s[10], version: s[11], updated: s[12], by: s[13], says: s[14], known: true }; });
  D.skill = function (id) {
    var k = D.slug(id || 'mishka-blog-style'); var hit = D.SKILLS.filter(function (s) { return s.id === k || D.slug(s.title) === k; })[0];
    if (hit) { return hit; }
    var title = String(id);
    return { id: k, title: title, cat: 'Writing', files: 1, tokens: 300 + k.length * 17, when: 'A step needs "' + title + '".', pct: 6, where: 'all runs', steps: 1, bots: 0, tone: 'n', version: 1, updated: 'last month', by: 'lena', says: 'A short set of rules for "' + title + '".', known: false };
  };
  D.skillUsers = function (s) {
    var rows = [];
    D.workflows.forEach(function (w) { var u = D.uses(w); if (u.skills.some(function (x) { return D.slug(x) === D.slug(s.title) || D.slug(x) === s.id; })) {
      var ai = w.steps.filter(function (x) { return x.kind === 'ai' || x.kind === 'agent'; })[0] || w.steps[0];
      rows.push({ what: ai.name, where: w.name, kind: 'Workflow', wf: w.id, share: Math.min(99, s.pct + 20) + '%' }); } });
    var BOTS = { 'mishka-blog-style': ['Editor bot', 'Newsroom', 'newsroom'], 'humanizer': ['Editor bot', 'Newsroom', 'newsroom'], 'answer-from-the-docs': ['Docs answerer', 'Support desk', 'support'], 'refund-policy': ['Support triage', 'Support desk', 'support'], 'elixir-review': ['Release watcher', 'Release crew', 'release'], 'escalate-politely': ['Support triage', 'Support desk', 'support'] }[s.id];
    if (BOTS) { rows.push({ what: BOTS[0], where: BOTS[1], kind: 'Bot', bot: BOTS[0], team: BOTS[2], share: Math.max(4, s.pct - 20) + '%' }); }
    return rows;
  };

  // ---- clients of the hub
  D.CLIENTS = [
    { id: 'claude-code-lena', name: 'Claude Code', as: 'as Lena Fischer · her laptop', who: 'lena', kind: 'agent', group: 'Dev tools', calls: 214, online: true, icon: 'laptop', tone: 'l', sign: 'OAuth sign-in', since: '21 Oct', seen: 'now', seed: 11 },
    { id: 'editor-bot', name: 'Editor bot', as: 'as itself · level 2', who: '', kind: 'bot', group: 'Content tools', calls: 96, online: true, icon: 'bot', tone: 'g', sign: 'A bot account', since: '2 Sep', seen: 'now', seed: 23, team: 'newsroom' },
    { id: 'codex-oscar', name: 'Codex', as: 'as Oscar Ribeiro · his laptop', who: 'oscar', kind: 'agent', group: 'Dev tools', calls: 41, online: true, icon: 'laptop', tone: 'l', sign: 'OAuth sign-in', since: '3 Nov', seen: 'now', seed: 37 },
    { id: 'ci', name: 'CI pipeline', as: 'access key "ci-read" · read only', who: 'oscar', kind: 'key', group: 'Read only', calls: 1204, online: true, icon: 'server', tone: 'n', sign: 'Access key', since: '12 Aug', seen: 'now', seed: 41, key: 'ci-read', expires: '12 Feb 2027' },
    { id: 'cursor-ben', name: 'Cursor', as: 'as Ben Okafor · his laptop', who: 'ben', kind: 'agent', group: 'Dev tools', calls: 0, online: false, icon: 'laptop', tone: 'l', sign: 'OAuth sign-in', since: '29 Oct', seen: 'yesterday 17:40', seed: 53 },
    { id: 'digest-script', name: 'Digest script', as: 'access key "digest-read" · read only', who: 'alex', kind: 'key', group: 'Read only', calls: 3, online: false, icon: 'server', tone: 'n', sign: 'Access key', since: '1 Jul', seen: 'today 07:30', seed: 59, key: 'digest-read', expires: '1 Jan 2027' }
  ];
  D.client = function (id) {
    var k = D.slug(id || 'claude-code-lena'); var hit = D.CLIENTS.filter(function (c) { return c.id === k || D.slug(c.name) === k || (c.key && c.key === k); })[0];
    if (hit) { return hit; }
    var name = String(id);
    return { id: k, name: name, as: 'access key "' + k + '" · read only', who: 'oscar', kind: 'key', group: 'Read only', calls: 2 + k.length, online: false, icon: 'server', tone: 'n', sign: 'Access key', since: 'last month', seen: 'yesterday', seed: 5 + k.length * 7, key: k, expires: 'in 5 months', made: true };
  };
  D.HUBGROUPS = [
    { id: 'all', name: 'Everything', path: 'all', tools: 62, tokens: '410', mode: '3 search tools', who: 'For agents that search first', pct: 4, bg: '#1f9d6b', servers: ['cms', 'automation', 'github', 'linear', 'shop', 'files'] },
    { id: 'content', name: 'Content tools', path: 'content', tools: 24, tokens: '7,800', mode: 'full list', who: 'Blog, pages, media, knowledge', pct: 46, bg: '#8b87ea', servers: ['cms'] },
    { id: 'dev', name: 'Dev tools', path: 'dev', tools: 31, tokens: '11,900', mode: 'full list', who: 'GitHub, Linear, tasks, run control', pct: 74, bg: '#e0a23a', servers: ['automation', 'github', 'linear', 'files'] },
    { id: 'read', name: 'Read only', path: 'read', tools: 29, tokens: '8,600', mode: 'full list', who: 'Safe for scripts and CI', pct: 52, bg: '#8b87ea', servers: [] }
  ];
  // The live call log: one new line every 3 seconds, the same on every page.
  var CALLS = [
    ['Claude Code', 'claude-code-lena', 'blog.read_posts', 'ok', 31], ['Editor bot', 'editor-bot', 'blog.create_post', 'ok', 88], ['Codex', 'codex-oscar', 'github.open_pull_request', 'ask', 0], ['CI pipeline', 'ci', 'find_tools "open issues"', 'find', 12],
    ['Claude Code', 'claude-code-lena', 'shop.refund', 'refused', 4], ['Editor bot', 'editor-bot', 'knowledge.search', 'ok', 54], ['Comment moderation', 'wf:comment-moderation', 'blog.read_comment', 'ok', 22], ['CI pipeline', 'ci', 'github.list_issues', 'ok', 240],
    ['Claude Code', 'claude-code-lena', 'workflows.read', 'ok', 19], ['Share a published post', 'wf:share-post', 'telegram.send_message', 'ok', 180], ['Codex', 'codex-oscar', 'repo.search', 'ok', 61], ['Refund helper', 'wf:refund-helper', 'shop.find_order', 'ok', 1380],
    ['Editor bot', 'editor-bot', 'media.pick_image', 'ok', 47], ['CI pipeline', 'ci', 'runs.read', 'ok', 28], ['Comment moderation', 'wf:comment-moderation', 'blog.publish_comment', 'ok', 35], ['Claude Code', 'claude-code-lena', 'github.read_file', 'ok', 190]
  ];
  D.hubLog = function (T, n, filter) {
    var out = []; var head = Math.floor(T / 3); var i = head;
    while (out.length < n && i > head - 400) {
      var c = CALLS[((i % CALLS.length) + CALLS.length) % CALLS.length]; var secs = 14 * 3600 + 22 * 60 + 7 + i * 3;
      var hh = Math.floor(secs / 3600) % 24; var mm = Math.floor(secs / 60) % 60; var ss = secs % 60;
      var row = { n: i, t: (hh < 10 ? '0' : '') + hh + ':' + (mm < 10 ? '0' : '') + mm + ':' + (ss < 10 ? '0' : '') + ss, who: c[0], client: c[1], tool: c[2], res: c[3], ms: c[4], fresh: i === head };
      if (!filter || filter(row)) { out.push(row); }
      i--;
    }
    return out;
  };
  D.callText = function (r) { return r.res === 'ok' ? 'ok' : (r.res === 'ask' ? 'asked a person' : (r.res === 'refused' ? 'refused: not allowed for this user' : '3 results')); };
  D.callFg = function (r) { return r.res === 'ask' ? '#f0b453' : (r.res === 'refused' ? '#f08aa0' : '#c9c7d1'); };
  D.callDrawer = function (H, r) {
    var tool = r.tool.indexOf('find_tools') === 0 ? null : D.tool(r.tool); var tone = r.res === 'ok' || r.res === 'find' ? 'ok' : (r.res === 'ask' ? 'warn' : 'bad');
    return H.drawer({ title: r.tool, sub: r.who + ' · ' + r.t, icon: 'plug', tone: tone, chips: [[D.callText(r), tone], [r.res === 'ask' ? 'waiting' : r.ms + ' ms', 'mute']],
      sections: [
        { t: 'The call', rows: [['Caller', r.who], ['Acts as', r.client.indexOf('wf:') === 0 ? 'the workflow, at its level' : D.client(r.client).as], ['Tool', r.tool, 'mono'], ['Server', tool ? D.server(tool.server).name : 'the hub itself'], ['Time', r.res === 'ask' ? 'waits for a person' : r.ms + ' ms']] },
        { t: 'What was sent', code: tool ? '{ ' + tool.takes.split(', ').map(function (k) { return '"' + k.split(' ')[0] + '": "…"'; }).join(', ') + ' }' : '{ "query": "open issues" }' },
        (r.res === 'ok' ? { t: 'What came back', code: tool ? '{ ' + tool.gives.split(', ').map(function (k) { return '"' + k.split(' ')[0] + '": "…"'; }).join(', ') + ' }' : '' } : null),
        (r.res === 'find' ? { t: 'What came back', code: '[ "github.list_issues", "linear.list_issues", "github.read_issue" ]' } : null),
        (r.res === 'ask' ? { note: 'The default of this tool is "Asks first". A decision card went to the people who may answer. The call goes on when one of them says yes.', tone: 'warn' } : null),
        (r.res === 'refused' ? { note: 'The caller has no permission for this tool. Nothing was sent to the server, and the refusal is in the activity log.', tone: 'bad' } : null),
        { t: 'Kept with the call', list: [{ t: 'Long answers are shortened for the model', n: 'The full answer stays in the log for 30 days', tone: 'mute' }, { t: 'Secrets never appear here', n: 'Tokens and keys are replaced before the line is written', tone: 'mute' }] }
      ].filter(function (x) { return x && (x.code === undefined || x.code !== ''); }),
      actions: tool ? [{ label: 'Close' }, { label: 'Open the tool', kind: 'primary', file: 'Tool', sel: { tool: tool.name } }] : [{ label: 'Close' }] });
  };

  // ---- memories and notes
  D.MEMS = [
    { id: 'site', name: 'Site memory', sys: 'Built in', kind: 'Shared with the site', k: 'shared', count: '3,912 notes', used: 'Read by 61 workflows and 9 bots', who: 'everyone on mishka.tools', people: ['Lena Fischer', 'Oscar Ribeiro', 'Sara Nilsson'], icon: 'globe', tone: 'g' },
    { id: 'auto', name: 'Mishka Automation', sys: 'Built in', kind: 'One project', k: 'project', count: '1,730 notes', used: 'Read by the 14 workflows of this project', who: '4 people', people: ['Oscar Ribeiro', 'Lena Fischer', 'Mina Park'], icon: 'flow', tone: 'l' },
    { id: 'docs', name: 'Support answers', sys: 'Mishka Documents', kind: 'One project', k: 'project', count: '318 pages', used: 'Read by 3 Support bots · read only', who: '2 people', people: ['Sara Nilsson', 'Jonas Weber'], icon: 'book', tone: 'b' },
    { id: 'mine', name: 'My notebook', sys: 'Built in', kind: 'Yours alone', k: 'mine', count: '240 notes', used: 'Read only by runs you start', who: 'only you', people: ['Lena Fischer'], icon: 'user', tone: 'a' }
  ];
  D.SCOPES = [['site', 'Site', 3912], ['project', 'Project', 1204], ['workflow', 'Workflow', 418], ['run', 'Run', 96], ['step', 'Step', 12], ['user', 'Yours alone', 240]];
  D.MEMOF = { site: 'site', project: 'auto', workflow: 'auto', run: 'auto', step: 'auto', user: 'mine' };
  D.NSTATE = { fresh: ['Fresh', '#edf7f1', '#177a53', 'ok'], old: ['Marked old', '#f2f1ec', '#5c5a54', 'mute'], wait: ['Needs approval', '#fdf3dc', '#8a5a00', 'warn'], priv: ['Private', '#f2f1fc', '#4f4bcc', 'info'], gone: ['Archived', '#f2f1ec', '#5c5a54', 'mute'] };
  D.NKIND = { art: ['doc', '#fbf0e3', '#8a5a00', 'Article'], chat: ['chat', '#e9f6ef', '#177a53', 'Chat'], file: ['copy', '#eef1fb', '#3d55b8', 'File'], les: ['spark', '#eeedfb', '#4f4bcc', 'Lesson'], web: ['globe', '#eef1fb', '#3d55b8', 'Article'] };
  // [id, title, source, summary, tags, scope text, scope key, kind, state, read in runs, seed, added by, added on]
  var NT = [
    ['mcp-server', 'Your app already has an MCP server', 'ash-hq.org · saved from a link', 'Ash AI can expose declared actions as MCP tools. The server lists only what the resource declares, so permissions stay in one place.', ['mcp', 'ash-ai'], 'Project · Mishka Automation', 'project', 'art', 'fresh', 14, 11, 'lena', 'today'],
    ['house-style', 'House style for Mishka blog posts', 'lesson · approved 2 Nov by Lena Fischer', 'Short sentences in active voice. No sales words. Name the whole stack, never Elixir alone.', ['writing', 'brand'], 'Site · mishka.tools', 'site', 'les', 'fresh', 212, 23, 'lena', '2 Nov'],
    ['multi-site', 'Multi-site: one install, many domains', 'Telegram · forwarded by Lena Fischer', 'Each site has its own domain, pages and users. Every row carries the site it belongs to.', ['cms', 'tenancy'], 'Workflow · Publish a post from a URL', 'workflow', 'chat', 'fresh', 31, 37, 'lena', '4 Nov'],
    ['cite-changelog', 'Reviewer said: cite the changelog', 'decision card · rejected draft, run #48,102', 'A lesson proposed from a rejection. It waits for a person to approve it and to pick how far it reaches.', ['lesson', 'proposed'], 'Workflow · Publish a post from a URL', 'workflow', 'les', 'wait', 0, 41, 'lena', '11 Nov'],
    ['sources-48214', 'Sources for run #48,214', '5 pages fetched by the step "Fetch the page"', 'What one draft was built from. It leaves search when the run is archived, and stays in the run record.', ['research'], 'Run · #48,214', 'run', 'web', 'fresh', 1, 53, 'lena', 'today'],
    ['draft-outline', 'Draft outline', 'output of the step "Draft the post"', 'The outline the writer made, kept so a fix round can read what it planned before it rewrites.', ['outline'], 'Step · Draft the post', 'step', 'file', 'fresh', 2, 61, 'lena', 'today'],
    ['pricing-october', 'Pricing table, October', 'pricing-2026-10.pdf', 'Old plan names and prices. Kept for the record. A newer note replaced it on 3 November.', ['pricing'], 'Site · mishka.tools', 'site', 'file', 'old', 0, 73, 'jonas', '1 Oct'],
    ['trust-ladder', 'My notes on the Trust Ladder', 'pasted text', 'Raise autonomy from evidence: the scope, the failure modes, cases seen, a tested undo and an expiry date.', ['autonomy'], 'Yours alone', 'user', 'art', 'priv', 3, 89, 'lena', '6 Nov'],
    ['pricing-november', 'Pricing table, November', 'pricing-2026-11.pdf', 'The current plan names and prices. It replaced the October table on 3 November.', ['pricing'], 'Site · mishka.tools', 'site', 'file', 'fresh', 44, 97, 'lena', '3 Nov'],
    ['tenancy-rules', 'Tenancy rules for extensions', 'docs.mishka.tools · saved from a link', 'Every resource carries the site id. A user of another site cannot read it.', ['cms', 'tenancy'], 'Project · Mishka Automation', 'project', 'art', 'fresh', 27, 101, 'oscar', '29 Oct'],
    ['domains-checklist', 'Domains and certificates checklist', 'Slack #ops · saved with a bookmark', 'Add the domain, wait for the certificate, then switch the default site.', ['ops', 'domains'], 'Site · mishka.tools', 'site', 'chat', 'fresh', 9, 107, 'alex', '22 Oct'],
    ['refund-lesson', 'Refunds above $100 need a person', 'lesson · learned by Refund helper from 6 decisions', 'Six cards in a row were approved only after a person checked the order. The helper now asks at $100.', ['lesson', 'commerce'], 'Run · #48,190', 'run', 'les', 'wait', 0, 113, 'sara', '10 Nov'],
    ['competitors', 'Summary of competitors.xlsx', 'competitors.xlsx · 3 sheets, 41 rows', 'Five products compared by price, hosting and plugin model. Captured today, asks to be shared with the project.', ['market'], 'Yours alone', 'user', 'file', 'wait', 0, 127, 'lena', 'today'],
    ['voice-note-oscar', 'Voice note from Oscar, written out', 'Telegram · a voice message', 'The plan for the hub: one address, groups of tools, and a search tool for big lists.', ['hub', 'plan'], 'Project · Mishka Automation', 'project', 'chat', 'fresh', 6, 131, 'oscar', 'today'],
    ['comment-rules', 'Rules for comments on the blog', 'pasted text · approved by Lena Fischer', 'No insults, no ads, no private data. A doubtful comment is held for an editor.', ['moderation'], 'Site · mishka.tools', 'site', 'art', 'fresh', 310, 137, 'lena', '12 Sep'],
    ['release-checklist', 'Release checklist', 'release.md · from the repository', 'Bump the version, run the full suite, tag, publish, then watch the first hour.', ['release'], 'Project · Mishka Automation', 'project', 'file', 'fresh', 12, 139, 'oscar', '18 Oct']
  ];
  D.NOTES = NT.map(function (n) { return { id: n[0], title: n[1], src: n[2], sum: n[3], tags: n[4], scope: n[5], key: n[6], kind: n[7], state: n[8], runs: n[9], seed: n[10], by: n[11], when: n[12], known: true }; });
  D.note = function (id) {
    var k = D.slug(id || 'multi-site'); var hit = D.NOTES.filter(function (n) { return n.id === k || D.slug(n.title) === k; })[0];
    if (hit) { return hit; }
    var title = String(id);
    return { id: k, title: title, src: 'pasted text', sum: 'A note kept for later runs. It was added by hand and has not been changed since.', tags: ['note'], scope: 'Site · mishka.tools', key: 'site', kind: 'art', state: 'fresh', runs: 2 + k.length % 9, seed: 7 + k.length * 3, by: 'lena', when: 'last week', known: false };
  };
  D.noteSearch = function (q, notes) {
    var words = String(q || '').toLowerCase().split(/[^a-z0-9$]+/).filter(function (w) { return w.length > 2 && ['the', 'and', 'for', 'how', 'from', 'one', 'our', 'what', 'with', 'many'].indexOf(w) < 0; });
    if (!words.length) { return []; }
    var syn = { sites: ['site', 'multi', 'tenancy', 'domain'], serve: ['domain', 'install'], install: ['install', 'domain'], price: ['pricing', 'plan'], prices: ['pricing', 'plan'], refund: ['refund', 'money'], mcp: ['mcp', 'hub', 'tools'], voice: ['style', 'voice', 'sentences'], write: ['style', 'writing'], release: ['release', 'changelog'] };
    return notes.map(function (n) {
      var text = (n.title + ' ' + n.sum + ' ' + n.tags.join(' ')).toLowerCase(); var exact = 0; var near = 0;
      words.forEach(function (w) { if (text.indexOf(w) >= 0) { exact++; } (syn[w] || []).forEach(function (s) { if (text.indexOf(s) >= 0) { near++; } }); });
      var vec = Math.min(0.72, near * 0.16 + exact * 0.1); var txt = Math.min(0.24, exact * 0.08);
      return { n: n, score: vec + txt, vec: vec, txt: txt };
    }).filter(function (r) { return r.score > 0.15; }).sort(function (a, b) { return b.score - a.score; }).slice(0, 4);
  };

  // Calls of one tool, newest first. Busy tools get a new row every few seconds.
  D.toolCalls = function (t, T, S) {
    if (!t.calls && t.pol === 2) { return [{ n: 0, t: '12:10:44', who: 'Claude Code', client: 'claude-code-lena', tool: t.name, res: 'refused', ms: 4, fresh: false }, { n: -1, t: '09:31:02', who: 'Release watcher', client: 'wf:fix-an-issue', tool: t.name, res: 'refused', ms: 3, fresh: false }]; }
    var users = D.toolUsers(t).map(function (u) { return [u.kind === 'Bot' ? u.what : u.where, u.kind === 'Bot' ? 'editor-bot' : 'wf:' + u.wf]; });
    D.CLIENTS.slice(0, 4).forEach(function (c, i) { if (((t.name.length + i) % 3 === 0 || !users.length) && (c.kind !== 'key' || t.risk === 'read')) { users.push([c.name, c.id]); } });
    if (!users.length) { users.push(['Claude Code', 'claude-code-lena']); }
    var period = t.calls > 250 ? 4 : (t.calls > 80 ? 9 : (t.calls > 20 ? 21 : 55)); var head = Math.floor(T / period); var out = [];
    for (var i = head; i > head - 14; i--) {
      var u = users[((i % users.length) + users.length) % users.length]; var secs = 14 * 3600 + 22 * 60 + 7 + i * period; var hh = Math.floor(secs / 3600) % 24; var mm = Math.floor(secs / 60) % 60; var ss = ((secs % 60) + 60) % 60; var h = Math.abs(i * 7 + t.name.length) % 11;
      var readOnly = u[1] === 'ci' || u[1] === 'digest-script';
      var res = D.polOf(t, S) === 2 || D.toolOff(t, S) || (readOnly && t.risk !== 'read') ? 'refused' : (D.polOf(t, S) === 1 && h < 6 ? 'ask' : (h === 9 && t.risk !== 'read' ? 'refused' : 'ok'));
      out.push({ n: i, t: (hh < 10 ? '0' : '') + hh + ':' + (mm < 10 ? '0' : '') + mm + ':' + (ss < 10 ? '0' : '') + ss, who: u[0], client: u[1], tool: t.name, res: res, ms: 18 + (h * 37 + t.name.length * 3) % (D.server(t.server).health === 'slow' ? 1500 : 260), fresh: i === head && T % period < 3 });
    }
    return out;
  };
  // ---- blocks: the parts a detail page is made of. Each page builds a list of blocks for its open tab.
  D.blk = function (H) {
    var base = function (o) { var b = { span: 12, t: '', sub: '', hasSub: false, acts: [], hasSeg: false, seg: [], isFacts: false, isTable: false, isList: false, isLog: false, isChoice: false, isText: false, isCode: false, isSpark: false, isChips: false, isEmpty: false, isError: false, isSkel: false, none: false, hasFoot: false, flat: false };
      Object.keys(o).forEach(function (k) { b[k] = o[k]; }); b.hasSub = !!b.sub;
      b.acts = (b.acts || []).map(function (a) { return { label: a[0], run: a[1], bd: a[2] === 'danger' ? '#f0d5dc' : (a[2] === 'primary' ? '#c3c1f0' : '#ecebe6'), bg: a[2] === 'primary' ? '#f2f1fc' : '#ffffff', fg: a[2] === 'danger' ? '#a23a52' : (a[2] === 'primary' ? '#4f4bcc' : '#3a382f') }; });
      return b; };
    var PILL = { ok: ['#edf7f1', '#177a53'], ask: ['#fdf3dc', '#8a5a00'], warn: ['#fdf3dc', '#8a5a00'], no: ['#fbeef1', '#a23a52'], bad: ['#fbeef1', '#a23a52'], some: ['#f2f1fc', '#4f4bcc'], info: ['#f2f1fc', '#4f4bcc'], n: ['#f2f1ec', '#5c5a54'], mute: ['#f2f1ec', '#5c5a54'] };
    var DOT = { ok: H.G, warn: H.A, ask: H.A, bad: H.R, no: H.R, info: H.I, some: H.I, mute: '#a8a5a0', n: '#a8a5a0' };
    var cell = function (c) {
      if (typeof c === 'string' || typeof c === 'number') { c = { t: String(c) }; }
      var o = { t: c.t === undefined ? '' : String(c.t), sub: c.sub || '', hasSub: !!c.sub, al: c.right ? 'right' : 'left', isPlain: false, isPill: false, isAct: false, isLinkCell: false,
        fs: c.big ? '13px' : '12.5px', fw: c.bold ? 700 : (c.mono ? 600 : 600), ff: c.mono ? "'JetBrains Mono', monospace" : 'inherit', fg: c.fg || (c.bold ? '#17161a' : '#5c5a54'), bg: 'transparent', bd: '#ecebe6', href: '', go: null, run: null };
      if (c.pill) { o.isPill = true; o.bg = PILL[c.pill][0]; o.fg = PILL[c.pill][1]; }
      else if (c.run) { o.isAct = true; o.run = c.run; o.fg = c.danger ? '#a23a52' : '#3a382f'; o.bd = c.danger ? '#f0d5dc' : '#ecebe6'; }
      else if (c.file) { o.isLinkCell = true; o.href = c.file + '.dc.html'; o.go = H.go(c.sel || {}, c.hint); }
      else { o.isPlain = true; }
      return o; };
    return {
      PILL: PILL, DOT: DOT,
      facts: function (t, sub, rows, o) { return base(Object.assign({ t: t, sub: sub, isFacts: true, facts: rows.map(function (r) { var link = r[2] && typeof r[2] === 'object';
        return { k: r[0], v: r[1], isText: !link, isLink: !!link, href: link ? r[2].file + '.dc.html' : '', go: link ? H.go(r[2].sel || {}, r[2].hint) : null, ff: r[2] === 'mono' ? "'JetBrains Mono', monospace" : 'inherit' }; }) }, o || {})); },
      table: function (t, sub, grid, heads, rows, o) { o = o || {};
        return base(Object.assign({ t: t, sub: sub, isTable: true, grid: grid, heads: heads.map(function (h) { return typeof h === 'string' ? { t: h, al: 'left' } : { t: h[0], al: 'right' }; }),
          rows: rows.map(function (r) { var kind = r.open ? 'btn' : (r.file ? 'link' : 'plain');
            return { isBtn: kind === 'btn', isLink: kind === 'link', isPlain: kind === 'plain', label: 'Open ' + String((r.cells[0] || {}).t || 'this row'), open: r.open || null, href: r.file ? r.file + '.dc.html' : '', go: r.file ? H.go(r.sel || {}, r.hint) : null, an: r.fresh ? 'mk-new 2.4s ease-out' : 'none', cells: r.cells.map(cell) }; }),
          none: rows.length === 0, noneTitle: o.noneTitle || 'Nothing here', noneText: o.noneText || '', hasFoot: !!o.foot, foot: o.foot || '' }, o)); },
      list: function (t, sub, rows, o) { return base(Object.assign({ t: t, sub: sub, isList: true, list: rows.map(function (r) {
        return { t: r.t, n: r.n || '', hasN: !!r.n, r: r.r || '', hasR: !!r.r, dot: DOT[r.tone || 'mute'], dotAn: r.pulse ? 'mk-pulse-i 1.8s infinite' : 'none', an: r.fresh ? 'mk-in .25s' : 'none',
          acts: (r.acts || []).map(function (a) { return { label: a[0], run: a[1], bd: a[2] === 'danger' ? '#f0d5dc' : (a[2] === 'ok' ? '#cfe9dc' : '#ecebe6'), bg: a[2] === 'ok' ? '#edf7f1' : '#ffffff', fg: a[2] === 'danger' ? '#a23a52' : (a[2] === 'ok' ? '#177a53' : '#3a382f') }; }) }; }) }, o || {})); },
      log: function (t, sub, lines, o) { return base(Object.assign({ t: t, sub: sub, isLog: true, lines: lines.map(function (l) { return { t: l[0], m: l[1], r: l[2] || '', fg: { ok: '#c9c7d1', warn: '#f0b453', bad: '#f08aa0', info: '#a5a1ff', n: '#8a877f' }[l[3] || 'ok'], an: l[4] ? 'mk-in .3s' : 'none' }; }) }, o || {})); },
      choice: function (t, sub, opts, o) { o = o || {}; return base(Object.assign({ t: t, sub: sub, isChoice: true, cgrid: 'repeat(' + (o.cols || opts.length) + ', minmax(0, 1fr))', opts: opts.map(function (p) {
        return { label: p.label, note: p.note || '', on: !!p.on, bd: p.on ? '#5b57d6' : '#e2e0d9', bg: p.on ? '#faf9ff' : (p.locked ? '#f7f6f3' : '#ffffff'), ring: p.on ? '5px solid #5b57d6' : '2px solid #cfcdc6', op: p.locked && !p.on ? '0.6' : '1', pick: p.pick }; }) }, o)); },
      text: function (t, sub, text, o) { return base(Object.assign({ t: t, sub: sub, isText: true, text: text }, o || {})); },
      code: function (t, sub, code, o) { return base(Object.assign({ t: t, sub: sub, isCode: true, code: code }, o || {})); },
      spark: function (t, sub, heights, from, to, o) { return base(Object.assign({ t: t, sub: sub, isSpark: true, bars: heights.map(function (h, i) { return { h: h + 'px', bg: i === heights.length - 1 ? '#6d69e6' : '#b9b6f2' }; }), from: from, to: to }, o || {})); },
      chips: function (t, sub, chips, o) { return base(Object.assign({ t: t, sub: sub, isChips: true, chips: chips }, o || {})); },
      empty: function (t, title, text, btn, run, o) { return base(Object.assign({ t: t, isEmpty: true, eTitle: title, eText: text, hasBtn: !!btn, eBtn: btn || '', eRun: run || null }, o || {})); },
      error: function (t, title, text, btn, run, busy, o) { return base(Object.assign({ t: t, isError: true, eTitle: title, eText: text, eBtn: busy ? 'Trying…' : btn, eRun: run, eBusy: !!busy, eOp: busy ? '0.6' : '1' }, o || {})); },
      skel: function (t, o) { return base(Object.assign({ t: t, isSkel: true, skel: ['92%', '78%', '86%', '64%', '81%'] }, o || {})); },
      stat: function (k, v, n, live) { var f = H.flip(live === undefined ? 0 : live); return { k: k, v: v, n: n, even: f.even, odd: f.odd }; },
      act: function (label, icon, run, kind) { return { label: label, icon: H.P[icon], run: run, bd: kind === 'danger' ? '#f0d5dc' : (kind === 'primary' ? 'transparent' : '#ecebe6'), bg: kind === 'primary' ? 'linear-gradient(140deg,#625ee0,#4f4bcc)' : '#ffffff', fg: kind === 'primary' ? '#ffffff' : (kind === 'danger' ? '#a23a52' : '#3a382f'), sh: kind === 'primary' ? '0 5px 14px rgba(79,75,204,0.28)' : 'none' }; },
      banner: function (tone, icon, title, text, btn, run, busy) { var T = { warn: ['#fffdf6', '#f0e1b8', '#fbf0e3', '#8a5a00'], bad: ['#fdf4f6', '#f0d5dc', '#fbe3e8', '#a23a52'], mute: ['#f7f6f3', '#e4e2dc', '#eceae4', '#5c5a54'], ok: ['#f3f8f4', '#cfe9dc', '#e2f1e8', '#177a53'] }[tone];
        return { show: true, bg: T[0], bd: T[1], tile: T[2], ink: T[3], icon: H.P[icon], title: title, text: text, hasBtn: !!btn, btn: busy ? 'Trying…' : (btn || ''), run: run || null, busy: !!busy, op: busy ? '0.6' : '1', hasLink: false, href: '', go: null, linkText: '' }; },
      linkBanner: function (tone, icon, title, text, linkText, file, sel) { var o = this.banner(tone, icon, title, text); o.hasLink = true; o.href = file + '.dc.html'; o.go = H.go(sel || {}); o.linkText = linkText; return o; },
      noBanner: { show: false }
    };
  };

  // ---- more for the detail pages of this family
  D.skillFiles = function (s) {
    var all = [['SKILL.md', 'When to use it, and the rules', 'Instructions', 'Always', 'ok'], ['examples/good.md', 'Three pieces of work done the right way', 'Example', 'When asked', 'some'], ['examples/avoid.md', 'What we never do, with the reason', 'Example', 'When asked', 'some'], ['reference/terms.md', 'Names and terms that must stay as they are', 'Reference', 'When asked', 'some'], ['scripts/check.sh', 'A script that checks the result', 'Script', 'When the step runs it', 'n']];
    var rows = all.slice(0, Math.max(1, s.files)); var left = s.tokens; var share = [0.5, 0.33, 0.17, 0.2, 0.1];
    return rows.map(function (f, i) { var tk = i === rows.length - 1 ? left : Math.round(s.tokens * share[i] / 10) * 10; left -= tk; return { path: f[0], what: f[1], kind: f[2], tokens: Math.max(60, tk), loads: f[3], tone: f[4] }; });
  };
  D.skillMd = function (s) { return '---\nname: ' + s.id + '\ndescription: ' + s.when + '\n---\n\n# ' + s.title + '\n\n' + s.says + '\n\n## Rules\n1. Read the input of the step first.\n2. Follow the rules above, in this order.\n3. When a rule cannot be met, say which one and why.\n\n## More\nSee examples/good.md before the first piece of work.'; };
  D.skillLoads = function (s, T) {
    var users = D.skillUsers(s); if (!users.length) { users = [{ what: 'A step', where: 'a workflow of the ' + s.cat + ' kind', kind: 'Workflow', wf: 'publish-post' }]; }
    var period = s.pct > 50 ? 7 : 19; var head = Math.floor(T / period); var out = [];
    for (var i = head; i > head - 6; i--) { var u = users[((i % users.length) + users.length) % users.length]; var secs = 14 * 3600 + 15 * 60 + i * period * 40; var hh = ((Math.floor(secs / 3600) % 24) + 24) % 24; var mm = ((Math.floor(secs / 60) % 60) + 60) % 60;
      out.push({ t: (hh < 10 ? '0' : '') + hh + ':' + (mm < 10 ? '0' : '') + mm, u: u, loaded: Math.abs(i * 13 + s.id.length) % 100 < Math.max(30, s.pct), fresh: i === head && T % period < 3 }); }
    return out;
  };
  D.MODELS = ['Claude Sonnet 5.5', 'Claude Haiku 5.5', 'Claude Opus 5.5', 'Claude Fable 5.2'];
  D.stepField = function (name) {
    var people = D.people.filter(function (p) { return p.approver; }).map(function (p) { return [p.id, p.name]; });
    var F = {
      'Model': { kind: 'select', opts: D.MODELS, val: D.MODELS[0], help: 'The models come from Settings. The step falls back to the next one when this one is down.' },
      'Model and effort': { kind: 'select', opts: ['Claude Sonnet 5.5 · medium effort', 'Claude Sonnet 5.5 · high effort', 'Claude Opus 5.5 · medium effort', 'Claude Haiku 5.5 · low effort'], val: 'Claude Sonnet 5.5 · medium effort', help: 'More effort costs more and takes longer.' },
      'Models': { kind: 'multi', opts: D.MODELS, val: D.MODELS.slice(0, 2), req: true, help: 'Two or three. Each one answers the same prompt.' },
      'Judge': { kind: 'select', opts: D.MODELS, val: D.MODELS[2], help: 'A model that is not one of the answering models.' },
      'Prompt': { kind: 'area', rows: 4, req: true, ph: 'Write a teaser of two sentences for this post.', help: 'It can use the output of earlier steps by name, like {{ fetch.text }}.' },
      'Rubric': { kind: 'area', rows: 3, req: true, ph: 'The answer names every source. It promises no date.' },
      'Task': { kind: 'area', rows: 3, req: true, ph: 'Fix the failing test in pages_test.exs.' },
      'Skills': { kind: 'multi', opts: D.SKILLS.slice(0, 8).map(function (s) { return [s.id, s.title]; }), val: ['mishka-blog-style'], help: 'A skill loads only when the work calls for it.' },
      'Tools and their policy': { kind: 'multi', opts: ['web.fetch', 'cms.search', 'knowledge.search', 'blog.create_post', 'blog.publish', 'media.pick_image'], val: ['web.fetch', 'cms.search'], help: 'Each tool keeps the default of the site, or you make it stricter here.' },
      'Rounds cap': { kind: 'num', unit: 'rounds', val: 12, min: 1, max: 40, help: 'The loop stops at this number, even when it is not done.' },
      'Fix rounds': { kind: 'num', unit: 'rounds', val: 2, min: 0, max: 5, help: 'How often it may try again after a failed check.' },
      'Cap': { kind: 'num', unit: 'items', val: 50, min: 1, max: 1000, req: true, help: 'Every loop has a cap. The run stops when it is reached.' },
      'Branches': { kind: 'num', unit: 'branches', val: 3, min: 2, max: 20 }, 'At once': { kind: 'num', unit: 'at once', val: 3, min: 1, max: 20 },
      'Time limit': { kind: 'num', unit: 'ms', val: 2000, min: 100, max: 30000 }, 'Memory limit': { kind: 'num', unit: 'MB', val: 32, min: 8, max: 256 },
      'For how long': { kind: 'num', unit: 'minutes', val: 30, min: 1, max: 43200 }, 'Or until': { kind: 'text', ph: 'a signal, like "order shipped"' },
      'Condition': { kind: 'text', req: true, ph: 'check.passed and draft.words > 200', help: 'A plain condition on the data so far. No code.' },
      'Then': { kind: 'select', opts: ['The next step', 'Another step', 'End the run'], val: 'The next step' }, 'Otherwise': { kind: 'select', opts: ['End the run', 'Another step', 'Ask a person'], val: 'End the run' },
      'On error': { kind: 'select', opts: ['Stop the run', 'Skip the item', 'Ask a person'], val: 'Stop the run' }, 'If one fails': { kind: 'select', opts: ['Stop the others', 'Let the others finish'], val: 'Let the others finish' },
      'Wait for': { kind: 'select', opts: ['All branches', 'The first one', 'A number of them'], val: 'All branches' }, 'Over which list': { kind: 'select', opts: ['fetch.links', 'search.hits', 'orders'], val: 'fetch.links' },
      'Which workflow': { kind: 'select', opts: D.workflows.slice(0, 6).map(function (w) { return [w.id, w.name]; }), val: 'share-post' }, 'Input': { kind: 'kv', val: [['post', '']], phA: 'name', phB: 'value' },
      'Message': { kind: 'area', rows: 2, req: true, ph: 'The draft is ready for review.' }, 'Body': { kind: 'area', rows: 4, ph: 'The text, or the output of an earlier step' }, 'Title': { kind: 'text', req: true, ph: 'Why we built a multi-site CMS' },
      'Who may answer': { kind: 'multi', opts: people, val: ['lena'], req: true, reqText: 'Pick at least one person. A card nobody may answer would wait forever.' }, 'Who': { kind: 'multi', opts: people, val: ['lena'], req: true },
      'Expires after': { kind: 'select', opts: [['1', '1 hour'], ['4', '4 hours'], ['24', '24 hours'], ['72', '3 days']], val: '24' }, 'If it expires': { kind: 'select', opts: ['Stop the run', 'Ask the next person', 'Ask the owner'], val: 'Stop the run' },
      'Method': { kind: 'seg', opts: ['GET', 'POST', 'PUT', 'DELETE'], val: 'GET' }, 'Address': { kind: 'text', req: true, ph: 'https://api.example.com/v1/items', check: function (v) { return /^https:\/\//.test(String(v)) ? '' : 'An address starts with https://'; } },
      'Code': { kind: 'code', rows: 5, req: true, ph: 'return input.items:filter(function(i) return i.price > 0 end)' }, 'Schema': { kind: 'code', rows: 4, req: true, ph: '{ "title": "string", "price": "number" }' }, 'Template': { kind: 'area', rows: 2, ph: 'Hello {{ person.name }}' },
      'Pick': { kind: 'text', ph: 'title, url' }, 'Rename': { kind: 'kv', val: [['title', 'name']], phA: 'from', phB: 'to' }, 'Fields': { kind: 'kv', val: [['title', '']], phA: 'field', phB: 'value' },
      'Site': { kind: 'select', opts: D.sites.map(function (s) { return s[1]; }), val: 'mishka.tools' }, 'Post': { kind: 'select', opts: ['The post of an earlier step', 'A post by its id'], val: 'The post of an earlier step' }, 'When': { kind: 'seg', opts: ['Now', 'At a date'], val: 'Now' },
      'File': { kind: 'select', opts: ['The file of an earlier step', 'A file by its address'], val: 'The file of an earlier step' }, 'Folder': { kind: 'text', ph: 'blog/2026' }, 'Page': { kind: 'text', req: true, ph: '/pricing' },
      'Product': { kind: 'select', opts: ['Mishka CMS', 'Mishka Chelekom', 'Mishka Installer'], val: 'Mishka CMS' }, 'Version': { kind: 'select', opts: ['0.0.5', '0.0.4'], val: '0.0.5' },
      'Query': { kind: 'text', req: true, ph: 'how do we serve many sites' }, 'Kinds': { kind: 'multi', opts: ['Posts', 'Pages', 'Docs'], val: ['Posts', 'Docs'] }, 'From': { kind: 'select', opts: ['The output of the step before', 'A named output'], val: 'The output of the step before' },
      'Labels': { kind: 'kv', val: [['question', 'asks for help'], ['complaint', 'is unhappy']], phA: 'label', phB: 'what it means' },
      'Text or link': { kind: 'area', rows: 2, req: true, ph: 'https://… or the text to keep' }, 'Tags': { kind: 'text', ph: 'cms, tenancy' }, 'Scope': { kind: 'select', opts: ['This run', 'This workflow', 'The project', 'The site'], val: 'This workflow', help: 'Sharing wider than the workflow needs a person.' }, 'Widest scope': { kind: 'select', opts: ['This run', 'This workflow', 'The project', 'The site'], val: 'The project' },
      'Chat': { kind: 'select', opts: ['The chat that asked', 'Mishka Newsroom'], val: 'The chat that asked' }, 'Channel': { kind: 'select', opts: ['#content', '#general', '#support'], val: '#content' }, 'Issue or pull request': { kind: 'text', req: true, ph: 'mishka-group/mishka_cms_core#412' },
      'Agent': { kind: 'select', opts: ['Claude Code', 'Codex', 'OpenCode'], val: 'Claude Code' }, 'Repository': { kind: 'select', opts: ['mishka-group/mishka_cms_core', 'mishka-group/mishka_blog', 'mishka-group/mishka_gervaz'], val: 'mishka-group/mishka_cms_core' },
      'Branch': { kind: 'text', ph: 'the branch of the run' }, 'Draft': { kind: 'toggle', val: true, note: 'Open it as a draft pull request.' }, 'Expect': { kind: 'text', ph: 'status 200 and the text "MishkaCMS"' },
      'Pack': { kind: 'select', opts: ['Content, standard', 'Code: tests, format, secrets', 'No private data', 'Safe for a public site'], val: 'Content, standard' }, 'Profile': { kind: 'select', opts: ['Standard', 'Strict', 'Only new findings'], val: 'Only new findings' },
      'Eval set': { kind: 'select', opts: ['Cases of this workflow', 'Cases of the Content project'], val: 'Cases of this workflow' }, 'Prompt version': { kind: 'select', opts: ['The live one', 'The draft'], val: 'The draft' }
    };
    var f = F[name] || { kind: 'text', ph: name.toLowerCase() };
    var o = { k: D.slug(name), label: name }; Object.keys(f).forEach(function (k) { o[k] = f[k]; });
    return o;
  };
  D.F.server = function (H, init, after) {
    var edit = !!(init && init.name);
    return { title: edit ? 'Edit "' + init.name + '"' : 'Add a server', sub: edit ? 'Its address, sign-in, tools and limits.' : 'An MCP server, an API or a local program. Its tools join the hub.', icon: 'server', w: 820, submit: edit ? 'Save the server' : 'Add the server', busy: edit ? 'Saving…' : 'Checking the address…',
      note: 'The hub reads the tool list after you save. Nothing can call a new tool until its default is set.', tabs: ['Address', 'Sign-in', 'Tools', 'Limits'],
      fields: [
        { tab: 0, k: 'name', label: 'Name', kind: 'text', req: true, len: 40, span: 2, ph: 'Sentry', help: 'Shown on the hub and in the call log.' },
        { tab: 0, k: 'kind', label: 'What is it?', kind: 'cards', cols: 3, val: 'out', opts: [['out', 'An MCP server', 'A server on the internet that speaks MCP.'], ['wrap', 'An API as tools', 'An OpenAPI file. Each operation you pick becomes a tool.'], ['bridge', 'A local program', 'It runs on a paired machine, behind a bridge. Never inside the CMS.']] },
        { tab: 0, k: 'addr', label: 'Address', kind: 'text', span: 2, req: true, ph: 'https://mcp.sentry.dev/mcp', when: { k: 'kind', in: ['out', 'wrap'] }, check: function (v) { return /^https:\/\/[^ ]+\.[^ ]+/.test(String(v)) ? '' : 'An address starts with https:// and names a host.'; }, help: 'Only https. The hub never calls an address inside your own network unless a master allows it.' },
        { tab: 0, k: 'transport', label: 'How it speaks', kind: 'select', val: 'http', when: { k: 'kind', is: 'out' }, opts: [['http', 'Streamable HTTP (recommended)'], ['sse', 'Server-sent events (older servers)']] },
        { tab: 0, k: 'spec', label: 'Address of the OpenAPI file', kind: 'text', span: 2, req: true, ph: 'https://api.example.com/openapi.json', when: { k: 'kind', is: 'wrap' } },
        { tab: 0, k: 'machine', label: 'Machine', kind: 'select', val: 'build', when: { k: 'kind', is: 'bridge' }, opts: [['build', 'Build machine'], ['oscar', 'Oscar’s laptop'], ['lena', 'Lena’s MacBook']], help: 'Machines are paired on the Coding agents page.' },
        { tab: 0, k: 'cmd', label: 'Command the bridge starts', kind: 'text', req: true, ph: 'npx -y @modelcontextprotocol/server-filesystem /srv/build', when: { k: 'kind', is: 'bridge' } },
        { tab: 1, k: 'auth', label: 'How callers sign in', kind: 'cards', cols: 3, val: 'oauth', opts: [['oauth', 'Each person signs in', 'OAuth. A call runs as the person who makes it.'], ['key', 'One shared key', 'Every call uses the same key, sealed on this site.'], ['none', 'No sign-in', 'For a public, read only server.']] },
        { tab: 1, k: 'i1', kind: 'info', when: { k: 'auth', is: 'oauth' }, text: 'A person signs in the first time they use a tool of this server. Until then they do not see its tools.' },
        { tab: 1, k: 'botMay', label: 'A bot may use the sign-in of its owner', kind: 'toggle', val: false, when: { k: 'auth', is: 'oauth' }, note: 'Off: a bot sees no tool of this server. On: the owner agrees once for each bot.' },
        { tab: 1, k: 'key', label: 'The key', kind: 'secret', span: 2, req: !edit, when: { k: 'auth', is: 'key' }, ph: edit ? 'leave empty to keep the sealed key' : 'paste the key', help: 'Sealed when saved. Nobody can read it again, not even a master.' },
        { tab: 1, k: 'header', label: 'Sent in the header', kind: 'text', val: 'Authorization', when: { k: 'auth', is: 'key' } },
        { tab: 1, k: 'i2', kind: 'info', tone: 'warn', when: { k: 'auth', is: 'none' }, text: 'Without a sign-in every caller looks the same to the server. Use it only for a server that gives public data.' },
        { tab: 2, k: 'prefix', label: 'Tool names start with', kind: 'text', req: true, ph: 'sentry.', check: function (v) { return /^[a-z][a-z0-9_]*\.$/.test(String(v)) ? '' : 'Small letters, then a dot, like "sentry."'; }, help: 'So two servers can never have a tool with the same name.' },
        { tab: 2, k: 'group', label: 'Tool group', kind: 'select', val: 'Dev tools', opts: ['Content tools', 'Dev tools', 'Commerce tools', 'Read only', 'A new group'], help: 'A client connects to one group and gets only its tools.' },
        { tab: 2, k: 'def', label: 'What its tools may do at first', kind: 'cards', cols: 3, val: 'risk', opts: [['risk', 'By risk', 'Reads run alone. Changes and outside actions ask first.'], ['ask', 'Everything asks first', 'A person says yes before each call.'], ['off', 'Everything is off', 'You turn each tool on by hand.']] },
        { tab: 2, k: 'shorten', label: 'Shorten an answer longer than', kind: 'num', unit: 'tokens', val: 8000, min: 500, max: 50000, help: 'The full answer stays in the call log.' },
        { tab: 3, k: 'rate', label: 'Calls a minute, for one caller', kind: 'num', unit: 'a minute', val: 120, min: 1, max: 6000, req: true, help: 'A caller over the limit is refused and told when to try again.' },
        { tab: 3, k: 'timeout', label: 'Give up after', kind: 'num', unit: 'seconds', val: 20, min: 1, max: 300, req: true },
        { tab: 3, k: 'breakAfter', label: 'Stop calling it after', kind: 'num', unit: 'failures in a row', val: 5, min: 1, max: 50, req: true, help: 'The circuit breaker. The server then shows as unreachable.' },
        { tab: 3, k: 'breakFor', label: 'Try again after', kind: 'num', unit: 'seconds', val: 60, min: 5, max: 3600, req: true },
        { tab: 3, k: 'retry', label: 'When one call fails', kind: 'select', span: 2, val: 'once', opts: [['no', 'Do not try again'], ['once', 'Try once more, for calls that only read'], ['twice', 'Try twice more, waiting longer each time']] }
      ],
      done: function (v) { if (after) { after(v); } } };
  };
  D.SIGNINS = { github: [['oscar', '2 Sep', 'today 14:21'], ['lena', '21 Oct', 'today 14:12'], ['ben', '29 Oct', 'yesterday'], ['mina', '3 Oct', '4 days ago'], ['sara', '11 Oct', 'last week'], ['tara', '6 Nov', 'today 09:02'], ['alex', '1 Sep', 'last month']], linear: [['oscar', '9 Sep', 'today 11:40'], ['ben', '29 Oct', 'yesterday'], ['tara', '6 Nov', '2 days ago'], ['lena', '2 Oct', 'last week']] };
  D.noteReads = function (n) {
    var W = { 'multi-site': 'publish-post', 'house-style': 'publish-post', 'mcp-server': 'fix-an-issue', 'comment-rules': 'comment-moderation', 'pricing-november': 'refund-helper', 'tenancy-rules': 'fix-an-issue', 'release-checklist': 'changelog-writer', 'domains-checklist': 'weekly-audit' }[n.id] || 'publish-post';
    var w = D.wf(W); var ai = w.steps.filter(function (s) { return s.kind === 'ai' || s.kind === 'agent'; })[0] || w.steps[0];
    if (!n.runs) { return []; }
    var rows = [{ wf: w.id, name: w.name, run: 48214, step: ai.name, when: 'today 14:15', ok: true }, { wf: w.id, name: w.name, run: 48196, step: ai.name, when: 'today 11:02', ok: true }];
    if (n.runs > 2) { rows.push({ bot: 'Support triage', team: 'support', name: 'Support triage', run: 0, step: 'Answer from the docs', when: 'today 10:40', ok: n.key === 'site' }); rows.push({ wf: 'changelog-writer', name: 'Changelog writer', run: 48077, step: 'Write the entry', when: 'yesterday', ok: n.key === 'site' || n.key === 'project' }); }
    if (n.runs > 30) { rows.push({ wf: 'share-post', name: 'Share a published post', run: 48240, step: 'Write the teaser', when: 'yesterday', ok: n.key === 'site' }); }
    return rows;
  };
  D.noteVersions = function (n, S) {
    var edits = (S.noteEdits || {})[n.id] || 0; var out = []; var i;
    for (i = edits; i > 0; i--) { out.push({ v: 'Version ' + (i + 1), what: 'Edited by you', by: 'you', when: 'just now', live: i === edits, id: n.id }); }
    if (n.id === 'pricing-november') { out.push({ v: edits ? 'Version 1' : 'This note', what: 'Replaced the October table', by: 'Lena Fischer', when: '3 Nov', live: !edits, id: n.id }); out.push({ v: 'Older note', what: 'Pricing table, October', by: 'Jonas Weber', when: '1 Oct', live: false, id: 'pricing-october', link: true }); return out; }
    if (n.id === 'pricing-october') { out.push({ v: 'Newer note', what: 'Pricing table, November', by: 'Lena Fischer', when: '3 Nov', live: true, id: 'pricing-november', link: true }); out.push({ v: 'This note', what: 'Marked old on 3 Nov', by: 'Jonas Weber', when: '1 Oct', live: false, id: n.id }); return out; }
    out.push({ v: edits ? 'Version 1' : 'This note', what: 'Kept: ' + n.src, by: D.person(n.by).name, when: n.when, live: !edits, id: n.id });
    return out;
  };
  // Changing what a tool may do by default: asks first, says what it means, and can be undone.
  D.askPolicy = function (H, t, k) {
    var S = H.S; var pol = D.polOf(t, S);
    if (k === pol) { return; }
    if (t.locked) { H.toast(t.pol === 2 ? '"' + t.name + '" is locked to "Never". Sign-in, settings, delete and production changes cannot be opened to bots.' : '"' + t.name + '" is locked: money moves only after a person says yes.', { tone: 'warn', ms: 6000 }); return; }
    var looser = k < pol;
    H.ask({ title: 'Set "' + t.name + '" to "' + D.POLICY[k][0] + '"?', text: (looser ? 'This gives every step and bot that uses it more freedom, on this site. ' : 'This is stricter. Steps and bots that use it follow at once. ') + D.POLICY[k][3] + ' ' + D.usedText(t) + ' use it now.', ok: 'Set it', tone: k === 2 ? 'danger' : undefined,
      reason: { label: 'Why (kept in the activity log)', ph: looser ? 'A month without a wrong call' : 'A caller used it in a wrong place', req: looser },
      then: function () { var o = {}; o[t.name] = k; H.put({ toolPol: o }); H.toast('"' + t.name + '" is set to "' + D.POLICY[k][0] + '" on this site.', { undo: function () { var u = {}; u[t.name] = pol; H.put({ toolPol: u }); } }); } })();
  };
  D.F.newSkill = function (H) {
    return { title: 'New skill', sub: 'A folder with a SKILL.md. A step or a bot loads it only when the work calls for it.', icon: 'book', w: 780, submit: 'Save as a draft', busy: 'Saving…',
      note: 'A new skill is a draft. It goes live after you add it to a step or a bot and its evals pass.', tabs: ['What it is', 'Its rules', 'Who may use it'],
      fields: [
        { tab: 0, k: 'title', label: 'Title', kind: 'text', req: true, len: 50, ph: 'Answer in the house voice', help: 'Shown on its card and in the builder.' },
        { tab: 0, k: 'id', label: 'Folder name', kind: 'text', req: true, len: 40, ph: 'house-voice', check: function (v) { return /^[a-z][a-z0-9-]*$/.test(String(v)) ? (D.SKILLS.some(function (s) { return s.id === v; }) ? 'A skill with this folder name exists.' : '') : 'Small letters, digits and "-" only.'; }, help: 'It cannot be changed later.' },
        { tab: 0, k: 'when', label: 'It loads when', kind: 'area', rows: 2, req: true, len: 200, ph: 'A step writes or edits a post for the Mishka blog.', help: 'One sentence about the work, not about the skill. The model reads only this to decide whether to load it.' },
        { tab: 0, k: 'cat', label: 'Category', kind: 'seg', val: 'Writing', opts: ['Writing', 'Engineering', 'Support'] },
        { tab: 1, k: 'md', label: 'SKILL.md: the rules', kind: 'code', rows: 9, req: true, val: '# Rules\n\n1. \n2. \n3. \n\n## When a rule cannot be met\nSay which one and why.', help: 'Plain steps a careful person would follow. Under 500 lines.' },
        { tab: 1, k: 'files', label: 'Other files', kind: 'kv', val: [], phA: 'path, like examples/good.md', phB: 'what it holds', addText: 'Add a file', help: 'Examples, reference lists, small scripts. They load only when SKILL.md points to them.' },
        { tab: 1, k: 'tools', label: 'Tools its scripts may call', kind: 'multi', val: [], opts: ['web.fetch', 'cms.search', 'knowledge.search', 'tests.run'], help: 'Most skills need none.' },
        { tab: 2, k: 'who', label: 'Who may use it', kind: 'cards', cols: 3, val: 'project', opts: [['me', 'Only me', 'Steps and bots that I own.'], ['project', 'One project', 'Everyone who may edit workflows there.'], ['site', 'The whole site', 'Every project of mishka.tools.']] },
        { tab: 2, k: 'project', label: 'Project', kind: 'select', val: 'Content', when: { k: 'who', is: 'project' }, opts: D.projects.map(function (p) { return p[0]; }) },
        { tab: 2, k: 'evals', label: 'Check it with evals before it goes live', kind: 'toggle', val: true, note: 'The eval suites of the steps and bots that use it run on every new version.' },
        { tab: 2, k: 'i', kind: 'info', tone: 'warn', when: { k: 'who', is: 'site' }, text: 'A skill for the whole site changes what every workflow may load. The site owner is told.' }
      ],
      done: function (v) { var made = (H.S.skillsMade || []).concat([{ id: v.id, title: v.title, cat: v.cat, when: v.when }]); H.put({ skillsMade: made, sel: { skill: v.title } }); H.toast('The skill "' + v.title + '" is saved as a draft.', { href: 'Skill.dc.html', linkText: 'Open it' }); } };
  };

  // One rule for numbers that grow while you watch, so a tool or a client shows the same count on every page.
  D.toolLive = function (t, T) { return t.calls > 20 ? Math.floor(T / (t.calls > 250 ? 4 : (t.calls > 80 ? 9 : 21))) : 0; };
  D.clientLive = function (c, T) { return Math.floor(T / (c.calls > 800 ? 2 : (c.calls > 150 ? 6 : 15))); };
