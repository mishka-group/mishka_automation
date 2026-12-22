// Local checks on the preview (../preview/app.html), which runs every page in a small stand-in runtime.
//   node test.mjs shot <Page> [out.png] [--state '{"k":1}'] [--store '{"sel":{}}'] [--view 1440x900] [--wait ms] [--click "text"] [--hover "aria-label"]
//   node test.mjs smoke [Page ...]     press every control of every page, report what does nothing or throws
//   node test.mjs static               rules on the built files: every control has a handler, holes resolve, no dashes
import fs from 'node:fs';
import path from 'node:path';

// puppeteer-core from this folder's node_modules, or the file PUPPETEER_CORE names.
const { default: puppeteer } = await import(process.env.PUPPETEER_CORE || 'puppeteer-core');

const KIT = path.dirname(new URL(import.meta.url).pathname);
const ROOT = path.dirname(KIT);
const [, , cmd, ...args] = process.argv;
const TAG = args.includes('--tag') ? args[args.indexOf('--tag') + 1] : '';
const SITE = args.includes('--app') ? args[args.indexOf('--app') + 1] : '';
const APP = SITE ? 'file://' + path.resolve(SITE) : 'file://' + path.join(ROOT, 'preview', TAG ? 'app-' + TAG + '.html' : 'app.html');
const flag = (n, d) => { const i = args.indexOf('--' + n); return i >= 0 ? args[i + 1] : d; };
const plain = args.filter((a, i) => !a.startsWith('--') && !(i > 0 && args[i - 1].startsWith('--')));
const sleep = ms => new Promise(r => setTimeout(r, ms));

async function open(browser, page, store, w = 1440, h = 900) {
  const tab = await browser.newPage();
  await tab.setViewport({ width: w, height: h, deviceScaleFactor: Number(flag('dsf', 1)) });
  const errs = [];
  tab.on('pageerror', e => errs.push('pageerror: ' + e.message));
  tab.on('console', m => { if (m.type() === 'error' && !/Failed to load resource/.test(m.text())) errs.push('console: ' + m.text().slice(0, 200)); });
  const base = store ? JSON.parse(store) : {};
  if (flag('t') !== undefined) { base.t0 = Date.now() - Number(flag('t')) * 1000; }
  await tab.evaluateOnNewDocument(s => { try { sessionStorage.clear(); if (s !== '{}') sessionStorage.setItem('mk-automation-3', s); } catch (e) {} }, JSON.stringify(base));
  await tab.goto(APP + '#' + page, { waitUntil: 'load' });
  await tab.waitForFunction(() => window.__mk && window.__mk.renders > 0, { timeout: 15000 }).catch(() => {});
  await Promise.race([tab.evaluate(() => document.fonts.ready.then(() => true)), sleep(6000)]);
  await sleep(250);
  return { tab, errs };
}

if (cmd === 'shot') {
  const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
  const [w, h] = flag('view', '1440x900').split('x').map(Number);
  const { tab, errs } = await open(browser, plain[0], flag('store', ''), w, h);
  if (flag('state')) { await tab.evaluate(s => window.__mk.set(JSON.parse(s)), flag('state')); }
  for (const t of (flag('click', '') || '').split('|').filter(Boolean)) {
    const ok = await tab.evaluate(text => { const els = [...document.querySelectorAll('[data-on-click], a[href]')].filter(e => e.textContent.replace(/\s+/g, ' ').trim().includes(text) || (e.getAttribute('aria-label') || '').includes(text)); const el = els.sort((a, b) => a.textContent.length - b.textContent.length)[0]; if (!el) return false; el.click(); return true; }, t);
    if (!ok) console.log('not found to click:', t);
    await sleep(Number(flag('pause', 300)));
  }
  if (flag('hover')) { // --hover "aria-label text": put the mouse on a control, for pictures of hover cards
    const box = await tab.evaluate(text => { const el = [...document.querySelectorAll('[aria-label]')].find(e => e.getAttribute('aria-label').includes(text)); if (!el) return null; el.scrollIntoView({ block: 'center' }); const r = el.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; }, flag('hover'));
    if (box) { await tab.mouse.move(box.x, box.y); await sleep(250); } else console.log('not found to hover:', flag('hover'));
  }
  await sleep(Number(flag('wait', 300)));
  const out = plain[1] || path.join(ROOT, 'preview', plain[0] + '.png');
  await tab.screenshot({ path: out, fullPage: flag('full', '1') === '1' });
  const info = await tab.evaluate(() => ({ page: window.__mk.page, h: document.documentElement.scrollHeight, errors: window.__mk.errors, missing: [...new Set(window.__mk.missing)].slice(0, 12) }));
  console.log(JSON.stringify(info), errs.join(' | '));
  await browser.close();
}

if (cmd === 'smoke') {
  const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
  const names = plain.length ? plain : fs.readdirSync(path.join(ROOT, 'project2')).filter(f => f.endsWith('.dc.html')).map(f => f.replace('.dc.html', '')).sort();
  let bad = 0;
  for (const name of names) {
    const { tab, errs } = await open(browser, name);
    const first = await tab.evaluate(() => ({ errors: window.__mk.errors.slice(), missing: [...new Set(window.__mk.missing)] }));
    const report = [];
    if (first.errors.length) report.push('ERRORS on load: ' + first.errors.join(' ; '));
    if (first.missing.length) report.push('holes with no value: ' + first.missing.slice(0, 10).join(', '));
    const tabsN = await tab.evaluate(() => document.querySelectorAll('main [role="tab"]').length);
    let dead = [], navs = 0, acted = 0, count = 0;
    for (let tb = 0; tb < Math.max(1, tabsN); tb++) {
    if (tabsN) { await tab.evaluate(k => { const t = document.querySelectorAll('main [role="tab"]')[k]; if (t) t.click(); }, tb); await sleep(60); }
    const here = await tab.evaluate(() => [...document.querySelectorAll('[data-on-click], a[href]')].filter(e => !e.closest('#mk-boards')).length); count += here;
    for (let i = 0; i < here; i++) {
      const r = await tab.evaluate(async (i, name) => {
        const sig = () => { const r = document.getElementById('mk-root'); return r.innerHTML.replace(/data-on-\w+="\d+"/g, '').replace(/\d+ s ago|\d+ s\b|\d+%|just now/g, ''); };
        const els = [...document.querySelectorAll('[data-on-click], a[href]')].filter(e => !e.closest('#mk-boards'));
        const el = els[i]; if (!el) return { skip: true };
        if (['aria-pressed', 'aria-selected', 'aria-current'].some(a => el.getAttribute(a) === 'true') || el.getAttribute('role') === 'tab') return { skip: true };
        const label = (el.getAttribute('aria-label') || el.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 50) || el.tagName;
        const before = sig(); const errs0 = window.__mk.errors.length;
        el.click();
        await new Promise(r => setTimeout(r, 40));
        const moved = window.__mk.page !== name; const href = el.getAttribute('href') || '';
        const changed = sig() !== before; const threw = window.__mk.errors.slice(errs0);
        if (moved) { window.__mk.mount(name); history.replaceState(null, '', '#' + name); await new Promise(r => setTimeout(r, 20)); }
        window.__mk.set({ form: null, dr: null, cf: null, pop: null, toasts: [] });
        await new Promise(r => setTimeout(r, 15));
        return { label, moved, changed, threw, ext: /^https?:/.test(href), anchor: href.startsWith('#') && href.length > 1 };
      }, i, name);
      if (r.skip) continue;
      if (r.threw.length) report.push('THROWS "' + r.label + '": ' + r.threw.join(' ; '));
      if (r.moved) navs++; else if (r.changed || r.ext || r.anchor) acted++; else dead.push(r.label);
    }
    }
    const uniq = [...new Set(dead)];
    if (uniq.length) report.push('nothing happens: ' + uniq.join(' | '));
    if (errs.length) report.push(errs.slice(0, 3).join(' ; '));
    bad += report.length;
    console.log((report.length ? 'FAIL ' : 'ok   ') + name + ': ' + count + ' controls, ' + navs + ' open a page, ' + acted + ' act here' + (report.length ? '\n     ' + report.join('\n     ') : ''));
    await tab.close();
  }
  await browser.close();
  process.exit(bad ? 1 : 0);
}

if (cmd === 'static') {
  const dir = path.join(ROOT, 'project2'); let bad = 0;
  const files = fs.readdirSync(dir).filter(f => f.endsWith('.dc.html')).sort();
  const names = new Set(files.map(f => f.replace('.dc.html', '')));
  for (const file of files) {
    const html = fs.readFileSync(path.join(dir, file), 'utf8'); const problems = [];
    const m = html.match(/<script type="text\/x-dc"[^>]*>([\s\S]*?)<\/script>/);
    const markup = html.slice(html.indexOf('<x-dc>'), m.index);
    const re = /<(button|a|span|div|label)\b([^>]*)>/g; let t;
    while ((t = re.exec(markup))) {
      const [tag, attrs] = [t[1], t[2]];
      const handler = /\son[A-Z]\w*="\{\{/.test(attrs); const href = (attrs.match(/\shref="([^"]*)"/) || [])[1];
      const pressable = tag === 'button' || tag === 'a' || /cursor: pointer/.test(attrs);
      if (!pressable) continue;
      if (tag === 'a' && href && href !== '#') { const target = href.match(/^(\w+)\.dc\.html$/); if (target && !names.has(target[1])) problems.push('link to a page that does not exist: ' + href); continue; }
      if (!handler) problems.push('a control without a handler: <' + tag + '> ' + markup.slice(t.index, t.index + 400).replace(/<svg[\s\S]*?<\/svg>/g, '').replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 50));
    }
    const odd = [...markup.matchAll(/\{\{([^}]*)\}\}/g)].map(x => x[1]).filter(x => !/^\s*[\w.$]+\s*$/.test(x));
    if (odd.length) problems.push('holes that are not a plain lookup: ' + odd.slice(0, 3).join(' | '));
    for (const tag of ['div', 'section', 'span', 'button', 'sc-for', 'sc-if', 'a', 'main', 'aside', 'header', 'nav', 'h1', 'h2', 'p', 'svg', 'select', 'textarea']) {
      const o = (markup.match(new RegExp('<' + tag + '(?=[\\s>])', 'g')) || []).length; const c = (markup.match(new RegExp('</' + tag + '>', 'g')) || []).length;
      if (o !== c) problems.push(`<${tag}> ${o} open, ${c} closed`);
    }
    if (/[—–]/.test(markup + m[1])) problems.push('em or en dash in text');
    try { new Function('DCLogic', m[1] + '\nreturn Component;'); } catch (e) { problems.push('the page script does not compile: ' + e.message); }
    { // a link or a button inside another one breaks the page on the real canvas: the HTML parser closes the outer one early
      const tg = /<(\/?)(a|button|select|textarea|option|p|table|tr|td|ul|li|h[1-6]|form|label)\b[^>]*>/g; let x; const open = []; const seen = new Set();
      while ((x = tg.exec(markup))) { const nm = x[2]; const inter = nm === 'a' || nm === 'button';
        if (x[1]) { const k = open.lastIndexOf(nm); if (k >= 0) open.splice(k, 1); continue; }
        if (inter && open.some(o => o === 'a' || o === 'button')) seen.add('<' + nm + '> inside <' + open.filter(o => o === 'a' || o === 'button').pop() + '>: ' + markup.slice(x.index, x.index + 90).replace(/\s+/g, ' '));
        if (nm === 'p' && open.includes('p')) seen.add('<p> inside <p>');
        if ((nm === 'a' || nm === 'button') && open.includes('label') ) {}
        if (!/\/>$/.test(x[0])) open.push(nm); }
      for (const t of seen) problems.push('nested control: ' + t); }
    if (/hint-placeholder/.test(markup) && (markup.match(/<sc-(for|if)\b(?![^>]*hint-placeholder)/g) || []).length) problems.push('sc tag without a hint');
    console.log(problems.length ? 'FAIL' : 'ok  ', file, [...new Set(problems)].slice(0, 8).join(' ; '));
    bad += problems.length;
  }
  process.exit(bad ? 1 : 0);
}

// node test.mjs tour [Page ...] [--out dir]   pictures for the issues: the page, each of its tabs, and each form window
if (cmd === 'tour') {
  const browser = await puppeteer.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true });
  const out = flag('out', path.join(ROOT, 'pics')); fs.mkdirSync(out, { recursive: true });
  const names = plain.length ? plain : fs.readdirSync(path.join(ROOT, 'project2')).filter(f => f.endsWith('.dc.html')).map(f => f.replace('.dc.html', '')).sort();
  const slug = s => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40);
  const index = {};
  const fresh = async (name) => {
    const base = flag('store', '') ? JSON.parse(flag('store')) : {}; base.t0 = Date.now() - 22000;
    const tab = await browser.newPage();
    await tab.setViewport({ width: 1440, height: 900, deviceScaleFactor: Number(flag('dsf', 1.5)) });
    await tab.evaluateOnNewDocument(s => { try { sessionStorage.clear(); sessionStorage.setItem('mk-automation-3', s); } catch (e) {} }, JSON.stringify(base));
    await tab.goto(APP + '#' + name, { waitUntil: 'load' });
    await Promise.race([tab.evaluate(() => document.fonts.ready.then(() => true)), sleep(6000)]);
    await sleep(350);
    return tab;
  };
  for (const name of names) {
    const items = [];
    let tab = await fresh(name);
    await tab.screenshot({ path: path.join(out, name + '.png'), fullPage: true }); items.push({ file: name + '.png', kind: 'page', label: '' });
    const tabs = await tab.evaluate(() => [...document.querySelectorAll('[role="tab"]')].map(t => t.textContent.replace(/\s+/g, ' ').trim().replace(/\s*[\d,./]+$/, '')));
    const forms = await tab.evaluate(() => { const H = window.__mk.inst()._H; return Object.keys(H.forms || {}).map(id => ({ id, title: H.forms[id].title || id })); });
    const seen = new Set();
    for (const f of forms) {
      if (seen.has(f.title)) continue; seen.add(f.title);
      const ok = await tab.evaluate(id => { const inst = window.__mk.inst(); const fn = inst._H.form(id); fn(); return !!document.querySelector('[role="dialog"][aria-label="Form"]'); }, f.id);
      if (!ok) { console.log('  form did not open: ' + name + ' ' + f.id); continue; }
      await sleep(260);
      const file = name + '-form-' + slug(f.title) + '.png'; await tab.screenshot({ path: path.join(out, file), fullPage: false }); items.push({ file, kind: 'form', label: f.title });
      await tab.evaluate(() => window.__mk.set({ form: null, fv: {}, fe: {}, ftab: 0 })); await sleep(40);
    }
    await tab.close();
    for (let k = 1; k < tabs.length; k++) {
      tab = await fresh(name);
      await tab.evaluate(k => { const t = document.querySelectorAll('[role="tab"]')[k]; if (t) t.click(); }, k); await sleep(420);
      const file = name + '-tab-' + slug(tabs[k]) + '.png'; await tab.screenshot({ path: path.join(out, file), fullPage: true }); items.push({ file, kind: 'tab', label: tabs[k] });
      const more = await tab.evaluate(() => { const H = window.__mk.inst()._H; return Object.keys(H.forms || {}).map(id => ({ id, title: H.forms[id].title || id })); });
      for (const f of more) { if (seen.has(f.title)) continue; seen.add(f.title);
        const ok = await tab.evaluate(id => { const inst = window.__mk.inst(); inst._H.form(id)(); return !!document.querySelector('[role="dialog"][aria-label="Form"]'); }, f.id);
        if (!ok) continue; await sleep(260);
        const ff = name + '-form-' + slug(f.title) + '.png'; await tab.screenshot({ path: path.join(out, ff), fullPage: false }); items.push({ file: ff, kind: 'form', label: f.title });
        await tab.evaluate(() => window.__mk.set({ form: null, fv: {}, fe: {}, ftab: 0 })); await sleep(40); }
      await tab.close();
    }
    index[name] = items;
    console.log(name + ': ' + items.length + ' pictures (' + items.filter(x => x.kind === 'tab').length + ' tabs, ' + items.filter(x => x.kind === 'form').length + ' forms)');
  }
  const idxFile = path.join(out, 'index.json'); const old = fs.existsSync(idxFile) ? JSON.parse(fs.readFileSync(idxFile, 'utf8')) : {};
  fs.writeFileSync(idxFile, JSON.stringify(Object.assign(old, index), null, 1));
  await browser.close();
}
