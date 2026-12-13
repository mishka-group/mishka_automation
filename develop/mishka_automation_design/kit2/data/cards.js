  // What each decision card shows: what the run wants to do, what happens next, why it asks, and its evidence.
  D.CARDKIND = { pub: ['Public change', '#fdf3dc', '#8a5a00'], out: ['Outside action', '#f2f1fc', '#4f4bcc'], risk: ['Risky action', '#fbeef1', '#a23a52'], ask: ['Question', '#f2f1ec', '#5c5a54'] };
  D.CARDDOC = {
    c1: { k: 'pub', from: 'Publish a post from a URL · step 6 of 9 · Content', subject: 'Why we built a multi-site CMS', body: 'One install that serves many sites, each with its own domain, pages and users. The draft explains the choice, the cost of the alternatives, and what we would do differently.', tags: ['1,180 words', '5 sources', 'Draft 4183'],
      next: [['Publish on Mishka Blog as you', 'public'], ['Send the link to the Telegram channel', 'outside'], ['Save what was learned', 'own notes']], why: 'This workflow is at level 2. Publishing is a public change, so a person decides.', who: 'Anyone with Blog · publish on mishka.tools',
      proof: [['Links resolve', 'passed', 'ok'], ['Grammar and spelling', 'passed', 'ok'], ['Rubric judge, another model', '8.6 of 10', 'ok'], ['Fix rounds used', '1 of 2', 'warn']], look: 'Read the draft',
      preview: { title: 'Draft 4183: Why we built a multi-site CMS', text: 'Most teams that run more than one site end up with more than one install. Each install has its own users, its own updates and its own bugs.\n\nWe wanted one install that serves many sites. Each site keeps its own domain, pages, media and people, and a master can see all of them.\n\nThis post explains why we chose that, what it cost us, and what we would do differently.' }, steps: ['Write the draft', 'Research and outline'] },
    c2: { k: 'out', from: 'Fix an issue · step 6 of 8 · Engineering', subject: 'mishka_cms_core 338: two redirects that differ only in the query share one cache entry', body: 'The agent reproduced the bug with a failing test, changed 2 files and 22 lines, and the test suite passes on the server.', tags: ['2 files', '+19 −3', 'tests pass'],
      next: [['Push the branch and open a draft pull request', 'outside'], ['Watch CI and answer review comments', 'outside']], why: 'This workflow dropped to level 1 today, so every outside action asks.', who: 'Maintainers of mishka_cms_core',
      proof: [['Failing test first', 'yes', 'ok'], ['Server checks', 'passed', 'ok'], ['Reviewer on another model', 'no findings', 'ok']], look: 'See the changes',
      preview: { title: 'Branch fix/redirect-cache-key', code: 'lib/mishka_cms_core/redirects/cache.ex\n- key = {site_id, path}\n+ key = {site_id, path, URI.encode_query(Enum.sort(query))}\n\ntest/mishka_cms_core/redirects_test.exs\n+ test "two redirects that differ only in the query get their own entry"' }, steps: ['Write the fix', 'Plan the fix'] },
    c3: { k: 'risk', from: 'Refund helper · step 4 of 6 · Commerce', subject: 'Refund $240.00 to the customer', body: 'The order arrived damaged, with photos. The limit for refunds without a person is $100.', tags: ['$240.00', 'photos attached', 'order 20418'],
      next: [['Refund through the payment provider', 'risky'], ['Answer the customer', 'outside']], why: 'Payments are a risky action. They ask at every level.', who: 'Commerce managers', proof: [['Order found', 'yes', 'ok'], ['Within policy', 'above the limit', 'warn'], ['Photos match the product', 'yes', 'ok']], look: 'See the ticket',
      preview: { title: 'Ticket 88213', text: '"The lamp arrived with a cracked base. Photos attached. I would like my money back."\n\nOrder 20418 · 1 item · $240.00 · delivered 9 Nov · paid by card.' }, steps: ['Decide', 'Find the order'] },
    c4: { k: 'ask', from: 'Docs translator · a bot on its own · Content', subject: 'Pick one tag for "Install on Coolify"', body: 'The classifier was not sure (0.52). It asks rather than guess.', tags: ['low confidence'], next: [['Save the tag and go on', 'change']], why: 'This bot is at level 3. It asks only when it is unsure.', who: 'Content team', proof: [['Confidence', '0.52', 'warn']], look: '',
      options: [['guides', 'Guides', 'Step by step, for a task'], ['reference', 'Reference', 'Facts to look up'], ['none', 'Neither', 'Leave it without a tag and tell the owner']], steps: [] },
    c5: { k: 'out', from: 'Digest writer · a bot on its own · Operations', subject: 'Weekly summary, 3 to 9 November', body: '28,410 runs, 96 failed, $96.20 spent. Three workflows ask for a higher level.', tags: ['Slack #general'], next: [['Post the message', 'outside']], why: 'It is the first time this bot posts to this channel.', who: 'Workspace owners', proof: [['Numbers match the ledger', 'yes', 'ok']], look: 'Read the message',
      preview: { title: 'Message for Slack #general', text: 'Weekly summary, 3 to 9 November\n28,410 runs finished, 96 failed.\n$96.20 spent of $150.\n3 workflows ask for a higher level.' }, steps: [] },
    c6: { k: 'out', from: 'Share a published post · step 3 of 6 · Content', subject: 'Teaser for "Release notes 0.0.5"', body: '"Mishka CMS 0.0.5 is out: nested menus, faster tables, and a migration tool that asks before it guesses."', tags: ['Telegram', 'Slack', '138 characters'], next: [['Pick the image', 'own notes'], ['Post to the channels', 'outside']], why: 'The tone check was unsure (0.62). Level 3 asks only when unsure.', who: 'Editors of mishka.tools',
      proof: [['Length', 'fits both channels', 'ok'], ['Tone judge', '0.62, unsure', 'warn'], ['Links resolve', 'passed', 'ok']], look: '', steps: ['Write the teaser'] },
    c7: { k: 'out', from: 'Coding job · mishka_blog 212 · Engineering', subject: 'mishka_blog 212: the feed shows drafts to signed-out readers', body: 'The agent reproduced the bug with a failing test, changed 2 files and 17 lines, and all 5 server checks pass.', tags: ['2 files', '+14 −3', '5 of 5 checks'],
      next: [['Push the branch auto/run-4190-feed-drafts', 'outside'], ['Open a draft pull request', 'outside']], why: 'A permission request from a coding agent becomes a decision. It covers this one call, on this branch.', who: 'You, because you started the job',
      proof: [['Failing test first', 'yes', 'ok'], ['Server checks', '5 of 5 passed', 'ok'], ['Reviewer on another model', 'no findings', 'ok']], look: 'See the changes',
      preview: { title: 'Branch auto/run-4190-feed-drafts', code: 'lib/mishka_blog/feed.ex   +9 −2\n- |> Ash.Query.filter(status != :archived)\n+ |> Ash.Query.filter(status == :published)\n+ |> Ash.Query.filter(published_at <= now())\n\ntest/mishka_blog/feed_test.exs   +5 −1\n+ test "a signed-out reader never sees a draft"' }, steps: [] }
  };
  D.ANSWERED = [
    ['Approve the post "What is new in the installer"', 'publish-post', 'ok', 'Approved', 'lena', '6 min', 'Published and shared to Telegram', 'from Telegram', ''],
    ['Let the coding agent push a fix', 'fix-an-issue', 'chg', 'Asked for changes', 'oscar', '41 min', 'Went back to "Write the fix", round 2 of 2', 'in the admin', 'The test only covers the signed-out reader. Add one for an editor.'],
    ['Refund $38.00, order 20391', 'refund-helper', 'ok', 'Approved', 'sara', '12 min', 'Refunded, and the customer was told', 'in the admin, a risky action', ''],
    ['Post the release note to Discord', 'share-post', 'no', 'Rejected', 'mina', '2 h', 'Stopped. The reason became a lesson to review', 'from Slack', 'Too early. The release is not tagged yet.'],
    ['Merge the lock file bump', 'nightly-cve', 'exp', 'Expired', '', '72 h', 'Stopped. An expired card is never approved', 'nobody answered', '']
  ];
  D.EXPIRED = [['Merge the lock file bump', 'nightly-cve', 'ended 2 days ago, after 72 h'], ['Send the weekly audit report', 'weekly-audit', 'ended 9 Nov, after 24 h']];

  // Older answers of today, made the same way every time, for "Show older answers".
  D.olderAnswers = function (n) {
    var POST = ['How we test extensions', 'Five things about Gervaz tables', 'Installer events, explained', 'A CMS without a build step', 'What a site admin can change', 'Faster tables with streams'];
    var KINDS = [
      function (i) { return ['Approve the post "' + POST[i % POST.length] + '"', 'publish-post', 'lena', 'Published and shared to Telegram', 'from Telegram']; },
      function (i) { return ['Refund $' + (24 + (i * 13) % 70) + '.00, order ' + (20300 + i * 7), 'refund-helper', 'sara', 'Refunded, and the customer was told', 'in the admin, a risky action']; },
      function (i) { return ['Use this teaser for "' + POST[(i + 2) % POST.length] + '"?', 'share-post', 'lena', 'Posted to Telegram and Slack', 'from Slack']; },
      function (i) { return ['Let the coding agent open a pull request', 'fix-an-issue', 'oscar', 'A draft pull request was opened', 'in the admin']; },
      function (i) { return ['Hold or publish a comment with a link', 'comment-moderation', 'mina', 'The comment was published', 'in the admin']; }
    ];
    var out = [];
    for (var i = 0; i < n; i++) { var r = KINDS[i % KINDS.length](i); var bad = i % 11 === 6; var chg = i % 7 === 3 && !bad;
      out.push([r[0], r[1], bad ? 'no' : (chg ? 'chg' : 'ok'), bad ? 'Rejected' : (chg ? 'Asked for changes' : 'Approved'), r[2], (2 + (i * 5) % 37) + ' min', bad ? 'Stopped. The reason became a lesson to review' : (chg ? 'Went back with a note, then asked again' : r[3]), r[4], bad ? 'Not this week. The campaign starts on Monday.' : (chg ? 'Shorter, and without the exclamation mark.' : '')]); }
    return out;
  };
