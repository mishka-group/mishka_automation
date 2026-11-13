"""Extra pictures of states the tour does not take. Writes ../pics/<Page>-state-<slug>.png and ../pics/extras.json."""
import json, subprocess, pathlib, sys
KIT = pathlib.Path(__file__).resolve().parent; PICS = KIT.parent / 'pics'
S = lambda **k: json.dumps(k)
X = [
 ('Main', 'all-sites', 'A master looks at all three sites', dict(store=S(site='all'), state=S(floor='site'))),
 ('Main', 'pulse-error', 'The Pulse could not be read: error with "Try again"', dict(state=S(pr='7d', pulseErr=True))),
 ('Workflows', 'board', 'Board view, by state', dict(state=S(view='board'))),
 ('Workflows', 'selected', 'Three rows selected, with the bulk bar', dict(state=S(sel={'fix-an-issue': True, 'publish-post': True, 'refund-helper': True}))),
 ('Workflows', 'archived', 'Archived workflows', dict(state=S(scope='archived'))),
 ('Workflows', 'nothing-found', 'A search that finds nothing', dict(state=S(q='zebra'))),
 ('Workflow', 'failing', 'State: failing', dict(store=S(sel={'wf': 'fix-an-issue'}))),
 ('Workflow', 'running', 'State: running', dict(store=S(sel={'wf': 'nightly-cve'}))),
 ('Workflow', 'healthy', 'State: healthy', dict(store=S(sel={'wf': 'share-post'}))),
 ('Workflow', 'paused', 'State: paused', dict(store=S(sel={'wf': 'weekly-audit'}))),
 ('Workflow', 'draft', 'State: draft, with what is missing before it can be published', dict(store=S(sel={'wf': 'translate-docs'}))),
 ('Run', 'running', 'A run that is going now', dict(store=S(sel={'wf': 'nightly-cve', 'run': 'latest', 'runState': ''}))),
 ('Run', 'failed', 'A failed run', dict(store=S(sel={'wf': 'fix-an-issue', 'run': 'latest', 'runState': 'fail'}))),
 ('Run', 'finished-with-a-skipped-step', 'A finished run with a skipped step', dict(store=S(sel={'wf': 'publish-post', 'run': '48201', 'runState': 'asked'}), state=S(step=7))),
 ('Run', 'stopped', 'A run a person stopped', dict(store=S(sel={'wf': 'welcome-email', 'run': '48122', 'runState': 'stopped'}))),
 ('Run', 'sandbox', 'A sandbox run', dict(store=S(sel={'wf': 'publish-post', 'run': '48207', 'runState': 'sandbox'}))),
 ('Runs', 'stopped-filter', 'Filter: stopped by a person', dict(state=S(filter='stopped'))),
 ('Runs', 'older-runs-error', 'Older runs could not be loaded', dict(state=S(moreErr=True))),
 ('Decisions', 'answered', 'Tab: answered', dict(state=S(dtab='answered'))),
 ('Decisions', 'expired', 'Tab: expired', dict(state=S(dtab='expired'))),
 ('Decisions', 'given', 'A card given to someone else', dict(store=S(given={'c1': {'to': 'mina', 'at': 2, 'note': ''}}), t='20')),
 ('Decisions', 'question', 'A question card with three answers', dict(state=S(cardId='c4'))),
 ('Decisions', 'coding-job', 'A card from a coding job', dict(state=S(cardId='c7'), t='80')),
 ('Templates', 'connect', 'Setup step 2: connect', dict(state=S(wstep=1))),
 ('Templates', 'fill-in', 'Setup step 3: fill in', dict(state=S(wstep=2))),
 ('Templates', 'try-it', 'Setup step 4: the sandbox try', dict(state=S(wstep=3, tryAt=0), t='40')),
 ('Editor', 'outline', 'Outline view', dict(state=S(view='outline'))),
 ('Editor', 'code', 'Code view', dict(state=S(view='code'))),
 ('Editor', 'group', 'A group is selected', dict(state=S(rail='group'))),
 ('Editor', 'assistant', 'The assistant with a proposal', dict(state=S(rail='assistant'))),
 ('Editor', 'publish', 'The publish panel', dict(state=S(rail='publish'))),
]
out = {}
only = sys.argv[1:]
for page, slug, label, o in X:
    if only and page not in only: continue
    f = '%s-state-%s.png' % (page, slug)
    cmd = ['node', 'test.mjs', 'shot', page, str(PICS / f), '--dsf', '1.5']
    for k in ('store', 'state', 't'):
        if k in o: cmd += ['--' + k, o[k]]
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=KIT)
    line = (r.stdout.strip().splitlines() or [''])[-1]
    ok = '"errors":[]' in line and '"missing":[]' in line
    print('ok  ' if ok else 'FAIL', f, line[:140])
    out.setdefault(page, []).append({'file': f, 'kind': 'state', 'label': label})
old = json.load(open(PICS / 'extras.json')) if (PICS / 'extras.json').exists() else {}
old.update(out); json.dump(old, open(PICS / 'extras.json', 'w'), indent=1)
