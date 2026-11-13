  // The record of one run: each step with its log, what it received and handed on, its config and its cost.
  (function () {
    var L = function (t, m, meta, kind) { var K = { tool: ['#6d69e6', '#17161a'], ok: [G, '#177a53'], warn: [A, '#8a5a00'], bad: [R, '#a23a52'] }[kind] || ['#cfcdc6', '#3a382f']; return { t: t, m: m, meta: meta || '', dot: K[0], fg: K[1] }; };
    var kv = function (pairs) { return pairs.map(function (p) { return { k: p[0], v: p[1] }; }); };
    var costs = function (calls, tokens, tools, total) { return [{ k: 'Model calls', v: calls, n: tokens }, { k: 'Tool calls', v: tools, n: 'through the hub' }, { k: 'Attempts', v: total[0], n: total[1] }, { k: 'Cost', v: total[2], n: 'of $0.50 for the run' }]; };
    D.RUNDOC = {};
    D.RUNDOC['publish-post'] = [
      { name: 'A URL arrives', key: 'trigger.chat', icon: 'bolt', tone: 'trigger', s: 'done', attempts: '1 attempt', time: '0 s', cost: '$0.00',
        log: [L('14:15:02', 'Telegram message from Lena Fischer became one signal', 'sig_41f0'), L('14:15:02', 'Trigger matched: a link in a direct chat with Editor bot'), L('14:15:02', 'Before the start: permission, level 2, budget and "already running" checked', '', 'ok'), L('14:15:02', 'Run started as Lena Fischer', 'run_8f3k2q', 'ok')],
        input: '{\n  "chat": "Editor bot",\n  "from": "Lena Fischer",\n  "text": "https://example.com/multi-site"\n}', output: '{\n  "url": "https://example.com/multi-site",\n  "sender": "lena"\n}',
        config: kv([['Starts from', 'A chat message in Telegram'], ['Starts as', 'The person who sent it'], ['Filter', 'The message holds a link'], ['A repeated message id', 'Starts nothing']]), costs: costs('0', 'no model', '0', ['1', 'no retry', '$0.00']) },
      { name: 'Fetch the page', key: 'http.request', icon: 'globe', tone: 'action', s: 'done', attempts: '1 attempt', time: '0.8 s', cost: '$0.00',
        log: [L('14:15:02', 'GET https://example.com/multi-site', '', 'tool'), L('14:15:03', 'Answer 200, 48 KB', '0.8 s', 'ok'), L('14:15:03', 'Kept the title and 4,210 words of readable text'), L('14:15:03', 'Output matched its schema', '', 'ok')],
        input: '{\n  "address": "https://example.com/multi-site",\n  "timeout": "20 s"\n}', output: '{\n  "title": "One install, many sites",\n  "text": "4,210 words"\n}',
        config: kv([['Address', 'trigger.url'], ['Timeout', '20 s'], ['Retries', '2, with backoff'], ['Risk class', 'Read'], ['At level 2', 'Runs alone'], ['If it still fails', 'Ask a person']]), costs: costs('0', 'no model', '1', ['1', 'no retry', '$0.00']) },
      { name: 'Research and outline', key: 'ai.agent', icon: 'spark', tone: 'ai', s: 'done', attempts: '1 attempt', time: '41 s', cost: '$0.03',
        prompt: 'Read the page below and search our notes and posts for what we already said about this topic.\nReturn an outline with 5 to 7 headings. Under each heading list the facts to use, each with its source.\nIf the page is thin, say so. Do not pad.',
        log: [L('14:15:03', 'Started with prompt v6 on Claude Sonnet 5.5', 'attempt 1'), L('14:15:03', 'Read fetch.title and fetch.text from the earlier step'), L('14:15:04', 'Skill loaded: brand-voice', '640 tokens'), L('14:15:09', 'Tool knowledge.search · runs alone · 3 notes', '54 ms', 'tool'), L('14:15:10', 'Tool blog.read_posts · runs alone · 4 posts', '31 ms', 'tool'), L('14:15:18', 'Tool web.fetch · runs alone · 2 pages', '1.2 s', 'tool'), L('14:15:44', 'Output matched its schema: 6 headings, 5 sources', '', 'ok'), L('14:15:44', 'Finished', '41 s · $0.03', 'ok')],
        input: '{\n  "title": "One install, many sites",\n  "text": "4,210 words"\n}', output: '{\n  "outline": "6 headings",\n  "sources": 5\n}',
        config: kv([['Who does the work', 'An API model'], ['Model', 'Claude Sonnet 5.5, effort medium'], ['If it fails', 'Claude Opus 5.5'], ['Tools', '3, all run alone'], ['Skills', 'brand-voice, seo-outline'], ['Checks', 'Output matches its schema'], ['At level 2', 'Runs alone: its tools only read'], ['Limits', '$0.40, 5 min, 2 retries']]), costs: costs('2', '9,840 in · 1,120 out · cache 71%', '3', ['1', 'no retry', '$0.03']) },
      { name: 'Write the draft', key: 'ai.agent', icon: 'spark', tone: 'ai', s: 'done', attempts: '2 attempts', time: '2m 43s', cost: '$0.14',
        prompt: 'Write a blog post from the outline, in our house style.\nUse only facts that appear in the sources. Add no numbers or names of your own.\nKeep it under 1,200 words. Save it as a draft and return the post id.',
        log: [L('14:15:44', 'Started with prompt v6 on Claude Opus 5.5', 'attempt 1'), L('14:15:44', 'Read research.outline and research.sources'), L('14:15:45', 'Skills loaded: mishka-blog-style, humanizer', '3,340 tokens'), L('14:16:20', 'Tool blog.read_tags · runs alone · 41 tags', '31 ms', 'tool'), L('14:17:31', 'Tool blog.create_post · runs alone · draft 4183 saved', '88 ms', 'tool'), L('14:17:49', 'Finished', '2m 05s · $0.11', 'ok'),
          L('14:17:51', 'Sent back by "Check the draft": one link returns 404', 'fix round 1 of 2', 'warn'), L('14:17:52', 'Started again with the finding added to the prompt', 'attempt 2'), L('14:18:28', 'Tool blog.create_post · runs alone · draft 4183 updated', '74 ms', 'tool'), L('14:18:30', 'Finished', '38 s · $0.03', 'ok')],
        input: '{\n  "outline": "6 headings",\n  "sources": 5,\n  "finding": "link /docs/installer/hooks returns 404"\n}', output: '{\n  "post_id": 4183,\n  "title": "Why we built a multi-site CMS",\n  "excerpt": "One install that serves many sites..."\n}',
        config: kv([['Who does the work', 'An API model'], ['Model', 'Claude Opus 5.5, effort medium'], ['If it fails', 'Claude Sonnet 5.5'], ['Tools', 'blog.create_post, media.upload, blog.read_tags'], ['Tool policy', 'All 3 run alone'], ['Skills', 'mishka-blog-style, humanizer, seo-meta'], ['Checks', 'Content, standard'], ['At level 2', 'Runs alone: a draft can be undone'], ['Limits', '$0.40, 5 min, 2 retries'], ['Knowledge', 'Reads site notes, writes run notes']]), costs: costs('4', '21,300 in · 3,480 out · cache 71%', '3', ['2', '1 fix round', '$0.14']) },
      { name: 'Check the draft', key: 'check.gate', icon: 'shield', tone: 'checks', s: 'done', attempts: '2 attempts', time: '32 s', cost: '$0.02',
        log: [L('14:17:49', 'Links resolve · failed: /docs/installer/hooks returns 404', 'verifier', 'bad'), L('14:17:50', 'Grammar and spelling · passed', 'rule', 'ok'), L('14:17:51', 'Rubric judge on Claude Haiku 5.5 · 8.1 of 10', 'judge', 'ok'), L('14:17:51', 'Gate closed: 1 new finding. Sent back to "Write the draft"', 'fix round 1 of 2', 'warn'),
          L('14:18:30', 'Links resolve · passed', 'verifier', 'ok'), L('14:18:31', 'Grammar and spelling · passed', 'rule', 'ok'), L('14:18:47', 'Rubric judge on Claude Haiku 5.5 · 8.6 of 10', 'judge', 'ok'), L('14:18:47', 'Gate open: no new finding', '18 s · $0.01', 'ok')],
        input: '{\n  "post_id": 4183\n}', output: '{\n  "passed": true,\n  "findings": 0,\n  "score": 8.6\n}',
        config: kv([['Check pack', 'Content'], ['Profile', 'Standard, 3 checks'], ['Judge model', 'Claude Haiku 5.5, not the writer'], ['Blocks on', 'New findings only'], ['Fix rounds', 'At most 2, then a person'], ['A missing proof', 'Counts as unknown, never pass']]), costs: costs('2', 'judge: 4,100 in · 220 out', '0', ['2', '1 fix round', '$0.02']) },
      { name: 'Approve the post', key: 'human.decision', icon: 'user', tone: 'human', s: 'wait', attempts: '1 attempt', time: '6m 50s', cost: '$0.00',
        log: [L('14:18:48', 'Decision card created for the editors of mishka.tools', 'expires in 1 h'), L('14:18:48', 'Shown in the admin and sent to Lena Fischer in Telegram'), L('14:18:48', 'Run parked. No job is running while it waits'), L('14:25:38', 'Still waiting for an answer', '54 min left', 'warn')],
        input: '{\n  "post_id": 4183,\n  "title": "Why we built a multi-site CMS",\n  "score": 8.6\n}', output: 'Nothing yet. The answer, who gave it and the reason come here.',
        config: kv([['Who may answer', 'Anyone with Blog · publish'], ['Expires after', '1 h'], ['If it expires', 'Stop the run, tell the sender'], ['Shown in', 'The admin and Telegram'], ['An agent', 'Can never answer it'], ['Why it asks', 'Level 2: publishing is a public change']]), costs: costs('0', 'no model', '0', ['1', 'waiting', '$0.00']) },
      { name: 'Publish on the blog', key: 'blog.publish_post', icon: 'doc', tone: 'cms', s: 'todo', attempts: 'not started', time: '', cost: '',
        log: [L('', 'Not reached yet. It runs when the post is approved.')], input: 'It will receive the post id and the answer of the approver.', output: 'Nothing yet.',
        config: kv([['Tool', 'blog.publish_post'], ['Runs as', 'The person who approved'], ['Risk class', 'Outside: a public change'], ['At level 2', 'Only after the approval before it'], ['Retries', '2, with backoff'], ['If it still fails', 'Ask a person']]), costs: costs('0', 'no model', '0', ['0', 'not started', '$0.00']) },
      { name: 'Share to the channel', key: 'telegram.send', icon: 'send', tone: 'action', s: 'todo', attempts: 'not started', time: '', cost: '',
        log: [L('', 'Not reached yet. It runs after the post is public, if sharing is on.')], input: 'It will receive the public address of the post.', output: 'Nothing yet.',
        config: kv([['Chat', 'The Mishka channel'], ['Only if', 'Sharing is switched on'], ['Connection', 'Telegram bot'], ['Risk class', 'Outside action'], ['At level 2', 'Covered by the same approval'], ['Retries', '2, with backoff']]), costs: costs('0', 'no model', '0', ['0', 'not started', '$0.00']) },
      { name: 'Save what was learned', key: 'knowledge.save', icon: 'data', tone: 'trigger', s: 'todo', attempts: 'not started', time: '', cost: '',
        log: [L('', 'Not reached yet. It is the last step of the run.')], input: 'It will receive the outcome and the reason of any rejection.', output: 'Nothing yet.',
        config: kv([['Saves to', 'Notes of this workflow'], ['Tags', 'From the post'], ['Sharing wider', 'Needs a person'], ['Risk class', 'Change it can undo'], ['At level 2', 'Runs alone'], ['Retries', '2, with backoff']]), costs: costs('0', 'no model', '0', ['0', 'not started', '$0.00']) }
    ];
    var clock = function (base, off) { var s = base + off; var h = Math.floor(s / 3600) % 24; var m = Math.floor(s / 60) % 60; var x = s % 60; var p = function (n) { return (n < 10 ? '0' : '') + n; }; return p(h) + ':' + p(m) + ':' + p(x); };
    var DUR = { auto: 2, tool: 3, ai: 7, check: 4, human: 2, agent: 9, branch: 1 };
    D.DUR = DUR; D.clock = clock;
    // A step record for any workflow, built from the kind of the step.
    D.stepDoc = function (w, i) {
      var known = D.RUNDOC[w.id]; if (known && known[i]) { return known[i]; }
      var s = w.steps[i]; var k = s.kind; var lv = w.level; var U = D.uses(w); var base = 14 * 3600 + 2 * 60; var off = 0; var j;
      for (j = 0; j < i; j++) { off += DUR[w.steps[j].kind] * 3; }
      var t = function (d) { return clock(base, off + d); };
      var tool = U.tools[i % Math.max(1, U.tools.length)] || 'cms.read';
      var outside = /outside|risky/.test(s.note);
      var prev = i ? w.steps[i - 1].name : 'the trigger';
      var model = (U.models[0] || 'Claude Haiku 5.5').replace(/ \(.*/, '');
      var o = { name: s.name, icon: D.KIND[k][3], tone: k };
      if (k === 'auto') { o.key = 'core.map'; o.log = [L(t(0), 'Read what the earlier step handed on'), L(t(0), 'Mapped the fields it needs'), L(t(1), 'Output matched its schema', '', 'ok')];
        o.input = '{\n  "from": "' + prev + '"\n}'; o.output = '{\n  "ok": true\n}';
        o.config = kv([['Kind', 'Plain automation'], ['Retries', '2, with backoff'], ['Risk class', 'Read'], ['At level ' + lv, 'Runs alone'], ['If it still fails', 'Stop the run']]); o.costs = costs('0', 'no model', '0', ['1', 'no retry', '$0.00']); }
      if (k === 'branch') { o.key = 'core.branch'; o.log = [L(t(0), 'Read the result of the step before'), L(t(0), 'The condition "the score is under 0.8" is false: took the first way', '', 'ok')];
        o.input = '{\n  "score": 0.94\n}'; o.output = '{\n  "way": "publish"\n}';
        o.config = kv([['Kind', 'Condition'], ['First way', 'Publish'], ['Other way', 'Hold for a person'], ['At level ' + lv, 'Runs alone']]); o.costs = costs('0', 'no model', '0', ['1', 'no retry', '$0.00']); }
      if (k === 'tool') { o.key = tool; o.log = [L(t(0), 'Guard: ' + (outside ? (lv <= 2 ? 'an outside action, a person said yes' : 'an outside action, allowed at level ' + lv) : 'a read, runs alone'), '', outside ? 'warn' : ''), L(t(1), 'Tool ' + tool + ' · called through the hub', '88 ms', 'tool'), L(t(2), 'Answer 200', '', 'ok'), L(t(2), 'Output matched its schema', '', 'ok')];
        o.input = '{\n  "tool": "' + tool + '"\n}'; o.output = '{\n  "status": 200\n}';
        o.config = kv([['Tool', tool], ['Runs as', D.person(w.owner).name], ['Risk class', outside ? 'Outside action' : 'Read'], ['At level ' + lv, outside && lv <= 2 ? 'Asks first' : 'Runs alone'], ['Retries', '2, with backoff'], ['If it still fails', 'Ask a person']]); o.costs = costs('0', 'no model', '1', ['1', 'no retry', '$0.00']); }
      if (k === 'ai') { o.key = 'ai.agent'; o.prompt = 'You are the "' + s.name + '" step of "' + w.name + '".\nUse only what the earlier steps gave you.\nAnswer in the output schema. If something is missing, say so.';
        o.log = [L(t(0), 'Started with prompt v' + (w.version || 1) + ' on ' + model, 'attempt 1'), L(t(0), 'Read the output of "' + prev + '"'), L(t(1), 'Skill loaded: ' + (U.skills[0] || 'house-style'), '640 tokens'), L(t(3), 'Tool ' + tool + ' · runs alone', '54 ms', 'tool'), L(t(6), 'Output matched its schema', '', 'ok'), L(t(6), 'Finished', '6 s · $0.01', 'ok')];
        o.input = '{\n  "text": "what the step before handed on"\n}'; o.output = '{\n  "result": "written",\n  "confidence": 0.94\n}';
        o.config = kv([['Who does the work', 'An API model'], ['Model', model + ', effort medium'], ['If it fails', 'The next model of the site'], ['Tools', U.tools.slice(0, 3).join(', ') || 'none'], ['Skills', U.skills.join(', ') || 'none'], ['Checks', 'Output matches its schema'], ['At level ' + lv, 'Runs alone: it only writes a draft'], ['Limits', '$0.40, 5 min, 2 retries']]); o.costs = costs('1', '3,120 in · 410 out · cache 64%', '1', ['1', 'no retry', '$0.01']); }
      if (k === 'check') { o.key = 'check.gate'; o.log = [L(t(0), 'Output has the needed fields · passed', 'rule', 'ok'), L(t(1), 'No private data · passed', 'rule', 'ok'), L(t(3), 'A judge on Claude Haiku 5.5 · 8.4 of 10', 'judge', 'ok'), L(t(3), 'Gate open: no new finding', '3 s · $0.01', 'ok')];
        o.input = '{\n  "from": "' + prev + '"\n}'; o.output = '{\n  "passed": true,\n  "findings": 0,\n  "score": 8.4\n}';
        o.config = kv([['Check pack', w.project], ['Profile', 'Standard, 3 checks'], ['Judge model', 'Claude Haiku 5.5, not the writer'], ['Blocks on', 'New findings only'], ['Fix rounds', 'At most 2, then a person'], ['A missing proof', 'Counts as unknown, never pass']]); o.costs = costs('1', 'judge: 2,900 in · 180 out', '0', ['1', 'no retry', '$0.01']); }
      if (k === 'human') { o.key = 'human.decision'; o.log = [L(t(0), 'Decision card created for the people who may answer', 'ends in 24 h'), L(t(0), 'Shown in the admin and sent to their chat'), L(t(0), 'Run parked. No job is running while it waits')];
        o.input = '{\n  "ask": "' + s.name + '"\n}'; o.output = 'Nothing yet. The answer, who gave it and the reason come here.';
        o.config = kv([['Who may answer', 'The people chosen in its settings'], ['Ends after', '24 h'], ['If nobody answers', 'Stop the run, tell the owner'], ['Shown in', 'The admin and a chat'], ['An agent', 'Can never answer it'], ['Why it asks', 'Level ' + lv + ': ' + D.levels[lv - 1][2].toLowerCase()]]); o.costs = costs('0', 'no model', '0', ['1', 'waiting', '$0.00']); }
      if (k === 'agent') { o.key = 'agent.code'; o.prompt = 'Reproduce the bug with a failing test first.\nMake the smallest change that turns it green.\nTouch nothing outside the files of the plan.';
        o.log = [L(t(0), 'Workspace opened on the server, branch fix/issue-412', 'Claude Code'), L(t(1), 'Wrote a failing test: test/mishka_cms_core/pages_test.exs', '', 'tool'), L(t(4), 'Edited lib/mishka_cms_core/pages.ex · 14 lines', '', 'tool'), L(t(7), 'Ran mix format · clean', '', 'ok'), L(t(8), 'Handed the branch to the next step', '8 s · $0.61', 'ok')];
        o.input = '{\n  "plan": "3 files",\n  "issue": "mishka_cms_core#412"\n}'; o.output = '{\n  "branch": "fix/issue-412",\n  "files": 2,\n  "lines": "+31 -6"\n}';
        o.config = kv([['Who does the work', 'A coding agent'], ['Agent', 'Claude Code on the server'], ['Workspace', 'Its own branch, no secrets'], ['Checks', 'Run by the next step'], ['At level ' + lv, 'Works alone, cannot push to main'], ['Limits', '$2.00, 20 min']]); o.costs = costs('9', '41,000 in · 6,200 out', '6', ['1', 'no retry', '$0.61']); }
      return o;
    };
  })();

  // Steps a run did not take, by workflow and by the kind of run: a step behind a condition that was false.
  D.SKIPS = { 'publish-post': { asked: { 7: 'The condition "sharing is on" was false for this post.' } }, 'share-post': { asked: { 3: 'The condition "the post has no image" was false.' } } };
