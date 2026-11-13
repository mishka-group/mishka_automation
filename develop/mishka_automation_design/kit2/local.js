// The local runtime of the design preview. It stands in for the canvas runtime:
// it renders a page (holes, sc-for, sc-if, handlers), keeps DOM nodes between renders the way React does,
// loads a page file the first time it is opened, and moves between pages on <a href="X.dc.html">.
(function () {
  var PAGES = {}; var NAMES = window.__NAMES__ || []; var SHELL = null; var pending = null;
  var BOOL = { checked: 1, disabled: 1, selected: 1, hidden: 1, open: 1, required: 1, readonly: 1 };
  function DCLogic() { this.state = undefined; this.props = {}; }
  DCLogic.prototype.setState = function (o) { var p = typeof o === 'function' ? o(this.state || {}) : o; this.state = Object.assign({}, this.state || {}, p); if (this.__render) { this.__render(); } };
  DCLogic.prototype.forceUpdate = function () { if (this.__render) { this.__render(); } };
  window.DCLogic = DCLogic;

  function esc(s) { return String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;'); }
  function parse(src) {
    var re = /<sc-for\b([^>]*)>|<\/sc-for>|<sc-if\b([^>]*)>|<\/sc-if>/g;
    var root = { type: 'root', children: [] }; var stack = [root]; var last = 0; var m;
    var hole = function (a, n) { var x = a.match(new RegExp('\\b' + n + '="\\{\\{\\s*([\\w.$]+)\\s*\\}\\}"')); return x ? x[1] : null; };
    var plain = function (a, n) { var x = a.match(new RegExp('\\b' + n + '="([^"]*)"')); return x ? x[1] : null; };
    while ((m = re.exec(src))) {
      if (m.index > last) { stack[stack.length - 1].children.push({ type: 'text', text: src.slice(last, m.index) }); }
      last = re.lastIndex;
      if (m[0].indexOf('<sc-for') === 0) { var f = { type: 'for', list: hole(m[1], 'list'), as: plain(m[1], 'as'), children: [] }; stack[stack.length - 1].children.push(f); stack.push(f); }
      else if (m[0].indexOf('<sc-if') === 0) { var c = { type: 'if', value: hole(m[2], 'value'), children: [] }; stack[stack.length - 1].children.push(c); stack.push(c); }
      else { stack.pop(); }
    }
    if (last < src.length) { root.children.push({ type: 'text', text: src.slice(last) }); }
    if (stack.length !== 1) { throw new Error('unbalanced sc tags'); }
    return root;
  }
  function get(scope, p) {
    if (p === 'true') { return true; } if (p === 'false') { return false; }
    var keys = p.split('.'); var s = scope;
    while (s && !(keys[0] in s.vars)) { s = s.parent; }
    var v = s ? s.vars : undefined;
    for (var i = 0; i < keys.length; i++) { v = v == null ? undefined : v[keys[i]]; }
    return v;
  }
  function render(node, scope, ctx) {
    if (node.type === 'text') {
      return node.text
        .replace(/\s(on[A-Z][A-Za-z]*)="\{\{\s*([\w.$]+)\s*\}\}"/g, function (_, ev, p) { var fn = get(scope, p); if (typeof fn !== 'function') { ctx.missing.push(p); return ''; } ctx.h.push(fn); return ' data-on-' + ev.slice(2).toLowerCase() + '="' + (ctx.h.length - 1) + '"'; })
        .replace(/\s([a-z-]+)="\{\{\s*([\w.$]+)\s*\}\}"/g, function (all, attr, p) { var v = get(scope, p);
          if (BOOL[attr]) { return v ? ' ' + attr : ''; }
          if (attr === 'value') { return ' value="' + esc(v == null ? '' : v) + '" data-ctl="1"'; }
          if (v === undefined) { ctx.missing.push(p); }
          return ' ' + attr + '="' + (v == null || typeof v === 'function' ? '' : esc(v)) + '"'; })
        .replace(/\{\{\s*([\w.$]+)\s*\}\}/g, function (_, p) { var v = get(scope, p); if (v === undefined) { ctx.missing.push(p); } return v == null || typeof v === 'function' ? '' : esc(v); });
    }
    if (node.type === 'for') {
      var list = get(scope, node.list) || [];
      return list.map(function (item, i) { var vars = { $index: i }; vars[node.as] = item; return node.children.map(function (c) { return render(c, { vars: vars, parent: scope }, ctx); }).join(''); }).join('');
    }
    if (node.type === 'if') { return get(scope, node.value) ? node.children.map(function (c) { return render(c, scope, ctx); }).join('') : ''; }
    return node.children.map(function (c) { return render(c, scope, ctx); }).join('');
  }
  function morph(a, b) {
    if (a.nodeType !== b.nodeType || a.nodeName !== b.nodeName || (a.nodeType === 1 && a.getAttribute('data-k') !== b.getAttribute('data-k'))) { a.replaceWith(b); return; }
    if (a.nodeType === 3) { if (a.nodeValue !== b.nodeValue) { a.nodeValue = b.nodeValue; } return; }
    if (a.nodeType !== 1) { return; }
    var i; var an = a.attributes; var bn = b.attributes;
    for (i = an.length - 1; i >= 0; i--) { if (!b.hasAttribute(an[i].name)) { a.removeAttribute(an[i].name); } }
    for (i = 0; i < bn.length; i++) { if (a.getAttribute(bn[i].name) !== bn[i].value) { a.setAttribute(bn[i].name, bn[i].value); } }
    var ac = Array.prototype.slice.call(a.childNodes); var bc = Array.prototype.slice.call(b.childNodes);
    for (i = 0; i < bc.length; i++) { if (i < ac.length) { morph(ac[i], bc[i]); } else { a.appendChild(bc[i]); } }
    for (i = bc.length; i < ac.length; i++) { ac[i].remove(); }
    if (a.hasAttribute('data-ctl')) { var v = a.getAttribute('value') || ''; if (a.value !== v) { a.value = v; } }
    if (a.tagName === 'INPUT' && (a.type === 'checkbox' || a.type === 'radio')) { a.checked = a.hasAttribute('checked'); }
  }

  var live = {}; var cur = null; var handlers = []; var root = document.getElementById('mk-root'); var head = document.getElementById('mk-head');
  window.__mk = { errors: [], missing: [], renders: 0, page: null, nav: [] };
  function paint() {
    if (!cur) { return; }
    var ctx = { h: [], missing: [] }; var vals;
    try { vals = cur.inst.renderVals(); } catch (e) { window.__mk.errors.push('renderVals: ' + e.message); console.error(e); return; }
    var html;
    try { html = render(cur.tree, { vars: vals, parent: null }, ctx); } catch (e2) { window.__mk.errors.push('render: ' + e2.message); return; }
    handlers = ctx.h; window.__mk.missing = ctx.missing; window.__mk.renders++;
    var box = document.createElement('div'); box.id = 'mk-root'; box.innerHTML = html;
    morph(root, box);
    Array.prototype.forEach.call(root.querySelectorAll('[data-ctl]'), function (el) { var v = el.getAttribute('value') || ''; if (el.value !== v && document.activeElement !== el) { el.value = v; } if (el.tagName === 'SELECT' && el.value !== v) { el.value = v; } });
  }
  // A page file calls this with its own parts. A page in the admin shell gives its main part; the builder gives a whole page.
  function put(s, a, b) { return s.split(a).join(b); }
  window.__page = function (name, rec) {
    var whole = rec.body !== undefined;
    PAGES[name] = { title: rec.title, head: whole ? rec.head : put(SHELL.head, '%%STYLE%%', rec.style || ''), body: whole ? rec.body : put(put(SHELL.body, '%%MINH%%', String(rec.h)), '%%MAIN%%', rec.main), script: rec.js };
  };
  function show(name) {
    var page = PAGES[name];
    if (!live[name]) {
      var C;
      try { C = new Function('DCLogic', 'MkBase', page.script + '\nreturn Component;')(DCLogic, window.MkBase); } catch (e) { window.__mk.errors.push('script ' + name + ': ' + e.message); console.error(e); return; }
      var inst = new C(); inst.props = {};
      live[name] = { inst: inst, tree: parse(page.body), fresh: true };
    }
    Object.keys(live).forEach(function (k) { live[k].inst.__render = null; });
    cur = live[name];
    head.innerHTML = page.head; document.title = page.title;
    root.innerHTML = '';
    cur.inst.__render = paint;
    paint();
    if (cur.fresh) { cur.fresh = false; try { if (cur.inst.componentDidMount) { cur.inst.componentDidMount(); } } catch (e3) { window.__mk.errors.push('mount: ' + e3.message); } }
    window.scrollTo(0, 0);
  }
  function mount(name) {
    if (NAMES.indexOf(name) < 0) { name = NAMES.indexOf('Main') >= 0 ? 'Main' : NAMES[0]; }
    window.__mk.page = name; window.__mk.nav.push(name); pending = name;
    if (PAGES[name]) { show(name); return; }
    var s = document.createElement('script'); s.src = 'pages/' + name + '.js';
    s.onload = function () { if (pending === name && PAGES[name]) { show(name); } };
    s.onerror = function () { window.__mk.errors.push('could not load pages/' + name + '.js'); };
    document.head.appendChild(s);
  }
  function fire(type, e) {
    var el = e.target;
    if (el && el.closest && el.closest('#mk-boards')) { return; }   // the list of boards is plain links, the browser follows them
    while (el && el !== document) {
      if (el.getAttribute) {
        var id = el.getAttribute('data-on-' + type);
        if (id !== null && handlers[+id]) { try { handlers[+id](e); } catch (err) { window.__mk.errors.push(type + ': ' + err.message); console.error(err); } if (type !== 'click') { return; } }
        if (type === 'click' && el.tagName === 'A') { var href = el.getAttribute('href') || '';
          if (/\.dc\.html$/.test(href)) { e.preventDefault(); location.hash = '#' + href.replace('.dc.html', '').replace(/^\//, ''); return; }
          if (href.charAt(0) === '#') { e.preventDefault(); var t = href.length > 1 && document.getElementById(href.slice(1)); if (t) { t.scrollIntoView({ block: 'start' }); } return; }
          e.preventDefault(); return; }
        if (id !== null) { return; }
      }
      el = el.parentNode;
    }
  }
  ['click', 'keydown', 'mousedown', 'mouseup', 'mousemove', 'mouseleave', 'dragstart', 'dragover', 'drop', 'dragend', 'submit'].forEach(function (t) { document.addEventListener(t, function (e) { fire(t, e); }, t === 'mouseleave'); });
  document.addEventListener('input', function (e) { fire('change', e); fire('input', e); });
  document.addEventListener('change', function (e) { var tag = e.target.tagName; if (tag === 'SELECT' || e.target.type === 'checkbox' || e.target.type === 'radio') { fire('change', e); } });
  window.addEventListener('hashchange', function () { mount(location.hash.slice(1)); });
  window.__mk.mount = mount;
  window.__mk.state = function () { return cur && cur.inst.state; };
  window.__mk.set = function (o) { cur.inst.setState(o); };
  window.__mk.inst = function () { return cur && cur.inst; };
  window.__mk.start = function () { SHELL = window.__SHELL__; mount(location.hash.slice(1) || 'Main'); };
})();
