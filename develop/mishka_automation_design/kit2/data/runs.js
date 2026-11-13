  // The list of all runs across workflows, newest first, with the live ones on top.
  D.allRuns = function (sim, S, H) {
    var out = []; var BY = { chat: 'Lena Fischer in Telegram', signal: 'GitHub', webhook: 'the help desk', event: 'a CMS event', schedule: 'the schedule', manual: 'by hand' };
    var push = function (w, r, extra) { var o = { wf: w.id, name: w.name, project: w.project, n: w.steps.length, no: r.no, state: r.sandbox ? 'sandbox' : r.state, done: r.state === 'ok' || r.state === 'asked' ? w.steps.length : 0, moving: false, prog: 0, by: r.by, when: r.when, dur: r.dur, cost: r.cost, step: r.step || '', key: String(r.no), runState: r.sandbox ? 'sandbox' : r.state };
      if (extra) { Object.keys(extra).forEach(function (k) { o[k] = extra[k]; }); } out.push(o); };
    if (S.started) { var mw = D.wfAny(S.started.wf, S); var V = D.runView(mw, sim, Object.assign({}, S, { sel: { wf: mw.id, run: 'latest' } }));
      push(mw, { no: V.no, state: V.state, by: 'you, by hand', when: V.when, dur: V.state === 'run' ? 'running' : H.dur(V.elapsed), cost: mw.cost, sandbox: V.sandbox && V.state === 'ok' }, { done: V.done, moving: V.moving, prog: V.prog, key: 'latest', runState: '', mine: true, step: V.state === 'ok' ? '' : mw.steps[Math.min(mw.steps.length - 1, V.done)].name }); }
    D.workflows.forEach(function (w) { var L = D.live(w, sim);
      if (L.state === 'run' || L.state === 'wait' || L.state === 'fail') { var r = D.wfRuns(w, sim)[0]; if (r) { push(w, r, { done: L.done, moving: L.moving, prog: L.prog, key: 'latest', runState: L.state, step: w.steps[Math.min(w.steps.length - 1, L.done)].name, dur: L.state === 'run' ? 'running' : r.dur }); } } });
    var oc = D.wf('order-confirmation'); var cm = D.wf('comment-moderation'); var sp = D.wf('share-post'); var k;
    var ocN = D.runNo(oc, sim); var cmN = D.runNo(cm, sim); var ocL = sim.loops[oc.id]; var cmL = sim.loops[cm.id];
    for (k = 0; k < 6; k++) {
      push(oc, { no: ocN - 1 - k, state: 'ok', by: 'a CMS event', when: H.ago(ocL.t + k * oc.loop.cycle - (ocL.running ? 0 : 5)), dur: '5 s', cost: '$0.00' }, { fresh: k === 0 && ocL.t < 3 });
      push(cm, { no: cmN - 1 - k, state: k === 4 ? 'asked' : 'ok', by: 'a CMS event', when: H.ago(cmL.t + k * cm.loop.cycle + 2), dur: '8 s', cost: '$0.004' }, { fresh: k === 0 && cmL.t < 3 });
    }
    D.workflows.forEach(function (w) { if (w.loop) { return; } D.wfRuns(w, sim).slice(1, 4).forEach(function (r) { if (!r.live) { push(w, r); } }); });
    return out;
  };
  D.RUNTOTAL = { today: [4312, 4258, 12, 31], week: [28410, 28102, 96, 204], month: [118300, 117020, 411, 860] };
