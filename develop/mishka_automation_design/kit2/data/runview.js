  // Where one run stands right now. It covers a run the visitor started, a live run of a looping workflow,
  // a run that waits for a person, a failed run, and finished ones (also a sandbox run and a stopped run).
  D.runView = function (w, sim, S) {
    var sel = S.sel || {}; var key = sel.run || 'latest'; var want = sel.runState || ''; var n = w.steps.length; var i;
    var durs = w.steps.map(function (s) { return D.DUR[s.kind]; });
    var walk = function (t, from) { var acc = 0; for (var j = from; j < n; j++) { if (t < acc + durs[j]) { return { done: j, prog: (t - acc) / durs[j], running: true, over: 0 }; } acc += durs[j]; } return { done: n, prog: 1, running: false, over: t - acc }; };
    var firstHuman = -1; w.steps.forEach(function (s, j) { if (firstHuman < 0 && s.kind === 'human') { firstHuman = j; } });
    var out = { n: n, sandbox: false, by: '', when: '', no: 0, card: null, mine: false, loop: false, asked: false, why: '', from: 0, over: 0, prog: 0, moving: false, elapsed: 0 };
    var stopped = (S.stopped || {})[w.id];
    var mine = S.started && S.started.wf === w.id && key === 'latest' ? S.started : null;
    if (mine) {
      var t = Math.max(0, sim.T - mine.at); var ans = S.startedAns && S.startedAns.at >= mine.at ? S.startedAns : null; var from = mine.from || 0;
      var hi = mine.sandbox ? -1 : (firstHuman >= from ? firstHuman : -1);
      out.no = 49600 + Math.floor(mine.at / 2); out.by = 'you, by hand'; out.when = t < 5 ? 'just now' : t + ' s ago'; out.sandbox = !!mine.sandbox; out.mine = true; out.from = from;
      if (stopped && stopped.at >= mine.at) { var ws = walk(stopped.at - mine.at, from); return Object.assign(out, { state: 'stopped', done: Math.min(ws.done, hi >= 0 ? hi : n), why: 'You stopped it', over: sim.T - stopped.at }); }
      var before = 0; for (i = from; i < (hi < 0 ? n : hi); i++) { before += durs[i]; }
      if (hi >= 0 && t >= before) {
        if (!ans) { return Object.assign(out, { state: 'wait', done: hi, elapsed: before, waited: t - before }); }
        if (ans.how !== 'approve') { return Object.assign(out, { state: 'stopped', done: hi, elapsed: before, over: sim.T - ans.at, why: ans.how === 'reject' ? 'You rejected it' : 'You sent it back for changes', asked: true }); }
        var w2 = walk(sim.T - ans.at, hi + 1);
        return Object.assign(out, { state: w2.running ? 'run' : 'ok', done: w2.done, prog: w2.prog, moving: w2.running, elapsed: before + Math.min(sim.T - ans.at, 999), over: w2.over, asked: true });
      }
      var w1 = walk(t, from);
      return Object.assign(out, { state: w1.running ? 'run' : 'ok', done: w1.done, prog: w1.prog, moving: w1.running, elapsed: t - w1.over, over: w1.over });
    }
    var L = D.live(w, sim); var st = want || L.state; if (st === 'pause' || st === 'draft') { st = 'ok'; }
    var rows = D.wfRuns(w, sim); var row = key === 'latest' ? rows[0] : rows.filter(function (r) { return String(r.no) === String(key).replace(/,/g, ''); })[0];
    out.no = row ? row.no : (parseInt(String(key).replace(/\D/g, ''), 10) || D.runNo(w, sim)); out.by = row ? row.by : D.person(w.owner).name + ', by hand'; out.when = row ? row.when : 'earlier today';
    var total = 0; durs.forEach(function (d) { total += d; });
    if (st === 'run') {
      var Lp = w.loop ? sim.loops[w.id] : null;
      if (!Lp && w.id !== 'nightly-cve' && w.id !== 'daily-digest') { var h = 0; for (i = 0; i < w.id.length; i++) { h = (h * 31 + w.id.charCodeAt(i)) % 97; } var cyc = total + 12; var x = (sim.T + h) % cyc; var wk = walk(x, 0); Lp = { n: Math.floor((sim.T + h) / cyc), step: wk.done, prog: wk.prog, running: wk.running, elapsed: Math.min(x, total), idle: wk.over }; }
      if (Lp) { out.loop = true; out.no = D.runNo(w, sim) + (w.loop ? 0 : Lp.n); out.when = 'now'; out.by = { chat: 'Lena Fischer in Telegram', signal: 'GitHub', webhook: 'the help desk', event: 'a CMS event', schedule: 'the schedule', manual: D.person(w.owner).name }[w.trig.kind];
        if (stopped && stopped.n === Lp.n) { return Object.assign(out, { state: 'stopped', done: Math.min(n - 1, stopped.done), why: 'You stopped it', over: sim.T - stopped.at }); }
        return Object.assign(out, { state: Lp.running ? 'run' : 'ok', done: Lp.running ? Lp.step : n, prog: Lp.prog, moving: Lp.running, elapsed: Lp.elapsed, over: Lp.idle, loopN: Lp.n }); }
      return Object.assign(out, { state: 'run', done: L.done, prog: L.prog, moving: true, elapsed: 60 + sim.T, when: 'today at 14:02', by: 'Oscar Ribeiro, by hand' });
    }
    if (st === 'wait') {
      var numKey = String(key).replace(/\D/g, '');
      var card = (key !== 'latest' && D.cards.filter(function (c) { return c.wf === w.id && String(c.run) === numKey; })[0]) || (key === 'latest' ? D.cards.filter(function (c) { return c.wf === w.id; })[0] : null) || null;
      if (card && card.run && w.state !== 'wait' && key === 'latest') { out.no = card.run; }
      var askAt = -1; if (card && card.step) { w.steps.forEach(function (sx, jx) { if (sx.name === card.step) { askAt = jx; } }); } if (askAt < 0) { askAt = firstHuman >= 0 ? firstHuman : (card ? w.done : n - 1); }
      if (card && sim.answered[card.id]) { var a = sim.answered[card.id]; var since = sim.T - a.at;
        if (a.how !== 'approve') { return Object.assign(out, { state: 'stopped', done: w.done, why: a.how === 'reject' ? 'You rejected it' : 'You sent it back for changes', over: since, asked: true, card: card }); }
        return Object.assign(out, { state: L.state === 'run' ? 'run' : 'ok', done: L.done, prog: L.prog, moving: L.moving, elapsed: 232 + since, over: Math.max(0, since - (n - w.done - 1) * 5), asked: true, card: card }); }
      var liveCard = sim.cards.filter(function (c) { return c.wf === w.id; })[0] || null;
      return Object.assign(out, { state: 'wait', done: askAt, card: card && sim.cards.filter(function (c) { return c.id === card.id; })[0] ? sim.cards.filter(function (c) { return c.id === card.id; })[0] : (key === 'latest' ? liveCard : null), elapsed: 232, waited: 410 + sim.T });
    }
    if (st === 'fail') { var fi = w.done; if (w.error) { w.steps.forEach(function (s, j) { if (s.name === w.error.step) { fi = j; } }); } return Object.assign(out, { state: 'fail', done: Math.min(n - 1, fi), elapsed: 72 }); }
    if (st === 'stopped') { return Object.assign(out, { state: 'stopped', done: Math.min(2, n - 1), why: 'Stopped by ' + D.person(w.owner).name, elapsed: 9 }); }
    return Object.assign(out, { state: 'ok', done: n, sandbox: st === 'sandbox', asked: st === 'asked', elapsed: total * 3 + 4 });
  };
  D.PRODUCED = {
    'publish-post': [['The post "Why we built a multi-site CMS" is public', 'mishka.tools/blog/why-we-built-a-multi-site-cms'], ['Shared to the Mishka channel in Telegram', 'one message'], ['2 notes saved to the notes of this workflow', '']],
    'order-confirmation': [['The confirmation email was sent', 'order 20431'], ['The order was marked as confirmed', '']],
    'comment-moderation': [['The comment was published', 'on "Release notes 0.0.5"']],
    'share-post': [['A teaser was posted to Telegram and Slack', '2 messages'], ['The run was added to the daily digest', '']],
    'refund-helper': [['$240.00 was refunded for order 20418', 'through the shop'], ['The customer got an answer', 'ticket 88213']],
    'fix-an-issue': [['Pull request #418 was opened', 'mishka-group/mishka_cms_core'], ['The issue got a comment with the plan', '']]
  };
