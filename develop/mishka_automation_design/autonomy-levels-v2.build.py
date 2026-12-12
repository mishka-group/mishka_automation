#!/usr/bin/env python3
"""Builds the Autonomy levels v2 mockup (static HTML, inline SVG). Numbers are real reads of
mishka_cms_dev on 2026-12-12 (All sites, master view)."""
import html, sys

OUT = sys.argv[1]
E = html.escape

# ---------- real numbers (All sites, read 2026-12-12) ----------
LADDER = {1: 335, 2: 853, 3: 338, 4: 94}
TOTAL = sum(LADDER.values())  # 1,620 (archived left out)
MOVES = {1: 73, 2: 197, 3: 79}  # open requests by move from -> from+1
ASKING = 349
STATUS = [("ready", "Ready to raise", 174), ("checks", "Needs checks", 173), ("runs", "Needs runs", 2)]
CLOSING = 15  # open requests that close by themselves within 7 days
MONTH = {"raised": 30, "dropped_alone": 14, "refused": 13}
DAYS = ["13 Nov", "14", "15", "16", "17", "18", "19", "20", "21", "22", "23", "24", "25", "26", "27",
        "28", "29", "30", "1 Dec", "2", "3", "4", "5", "6", "7", "8", "9", "10", "11", "12 Dec"]
RAISED = [0,1,1,1,2,0,1,1,1,1,0,3,0,2,1,1,2,5,4,3,2,2,1,2,2,2,2,2,5,3]
DROPPED = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,3,3,3,2,2,2,2,2,6,2]
REFUSED = [1,0,0,0,0,0,1,1,1,0,1,0,0,1,0,0,0,0,2,2,0,0,0,0,2,2,2,2,1,0]
LEDGER = [("all", "Everything", 690), ("raised", "Raised", 592), ("dropped", "Lowered", 68),
          ("refused", "Refused", 29), ("undone", "Taken back", 1), ("closed", "Closed", 0),
          ("expired", "Expired", 0)]
# step calls this month by kind: calls, asked a person first, a person refused
KINDS = [
    ("read", "Read", "search, fetch, list", 8334, 1375, 15, ["wait", "run", "run", "after"]),
    ("undo", "Change it can undo", "save a draft, add a tag", 2073, 383, 0, ["wait", "run", "run", "after"]),
    ("outside", "Outside action", "send a message, open a pull request", 4395, 3619, 54, ["wait", "wait", "unsure", "after"]),
    ("permanent", "Permanent change", "publish, merge, send money back", 4270, 3341, 58, ["wait", "wait", "unsure", "after"]),
]
RISKS = [("sign_in", "Sign-in", 966), ("payments", "Payments", 763), ("migrations", "Migrations", 993),
         ("production", "Production", 943), ("delete", "Delete", 1057)]
RULES = [  # site, pattern, refused this month
    ("scale-shop", "pay:*:refund", 41), ("scale-shop", "blog:*:destroy", 37),
    ("scale-shop", "installer:library:uninstall", 16), ("local-store", "installer:library:uninstall", 6),
    ("scale-site-08", "blog:*:destroy", 2)]
RULE_COUNT = 18
# rows of Requests: name, site, project, asked by, asked at, from, to, runs, in a row, checks done, checks need, status, closes
REQUESTS = [
    ("Scale Tag broken links 17", "scale-shop", "Scale Content", "Scale Omar", "16 Nov 05:37", 2, 3, 36, 23, 3, 3, "ready", "16 Dec"),
    ("Scale Tag price changes 15", "scale-shop", "Scale Finance", "Scale Ines", "19 Nov 08:11", 3, 4, 31, 20, 5, 5, "ready", "19 Dec"),
    ("Scale Tag broken links 1", "scale-shop", "Scale Content", "Scale Nora", "19 Nov 10:08", 1, 2, 37, 23, 1, 1, "ready", "19 Dec"),
    ("Scale Review old drafts 20", "scale-shop", "Scale Engineering", "Scale Omar", "20 Nov 05:26", 3, 4, 36, 23, 5, 5, "ready", "20 Dec"),
    ("Scale Review redirects 6", "scale-shop", "Scale Operations", "Scale Ines", "20 Nov 13:43", 1, 2, 31, 21, 1, 1, "ready", "20 Dec"),
    ("Archive release notes", "local-store", "Content", "Master", "29 Nov 18:56", 3, 4, 52, 52, 0, 5, "checks", "29 Dec"),
    ("Publish product pages", "local-store", "Content", "Lena Fischer", "10 Dec 14:29", 2, 3, 24, 24, 2, 3, "runs", "9 Jan"),
    ("Tag new comments", "local-store", "Content", "Mina Park", "10 Dec 14:30", 1, 2, 24, 24, 1, 1, "runs", "9 Jan"),
]
HISTORY = [  # kind, workflow, site, from, to, text, when, anyway
    ("raised", "Weekly link check", "local-store", 2, 3, "Raised without full evidence: link checks are reviewed by hand this week. Not on record: Representative runs. By you.", "today 15:41", True),
    ("dropped", "Fix an issue", "local-store", 2, 1, "By itself: 3 runs in a row failed.", "11 Dec 17:26", False),
    ("refused", "Refund small orders", "local-store", 2, 3, "Refused by Alex Brandt: No tested undo for a refund. It stays at level 2.", "11 Dec 14:29", False),
    ("dropped", "Summarize newsletter signups", "local-store", 3, 2, "By itself: the raise ended on 11 Dec.", "11 Dec 14:29", False),
    ("raised", "Index failed payments", "local-store", 3, 4, "Approved by Alex Brandt after 32 clean runs. It ran for weeks without a wrong action.", "11 Dec 14:29", False),
    ("dropped", "Draft new products", "local-store", 2, 1, "A check started to fail. · Alex Brandt", "11 Dec 14:29", False),
    ("raised", "Translate search terms", "local-store", 2, 3, "Approved by Alex Brandt after 30 clean runs.", "11 Dec 14:29", False),
    ("raised", "Report new products", "local-store", 2, 3, "Approved by Alex Brandt. Its record held at level 2: every run ended well.", "2 Dec 03:14", False),
]
LEVEL = {1: ("Assist", "Asks every time", "Every step that reads or changes something waits for a person."),
         2: ("Supervised", "Asks before outside actions", "Reads and changes it can undo run. Outside or permanent steps wait."),
         3: ("Trusted", "Asks when unsure", "For now it also asks before outside actions, until a confidence plugin can answer."),
         4: ("Autonomous", "Runs alone, reports after", "Every step runs on its own and is reported after. Risk classes still wait.")}


def n(v):
    return f"{v:,}"


def pct(v, t):
    return round(100 * v / t) if t else 0


# ---------- small pieces ----------
def lvl_chip(level, small=False):
    return f'<span class="lc l{level}{" sm" if small else ""}">{level}</span>'


def move(a, b):
    return f'<span class="move">{lvl_chip(a, True)}<svg width="14" height="10" viewBox="0 0 14 10"><path d="M1 5h11M8 1l4 4-4 4" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>{lvl_chip(b, True)}</span>'


def stair_icon(level, dark=False):
    out = []
    for i in range(4):
        h = 5 + i * 3
        on = i < level
        out.append(f'<rect x="{i*6}" y="{14-h}" width="4" height="{h}" rx="1" class="{"on" if on else "off"}"/>')
    return f'<svg class="stair{" dk" if dark else ""}" width="22" height="14" viewBox="0 0 22 14">{"".join(out)}</svg>'


def meter(label, have, need, tone=None):
    p = min(100, pct(have, need))
    done = have >= need
    tone = tone or ("ok" if done else "warn")
    return (f'<span class="meter" title="{label}: {have} of {need}"><span class="mt"><b>{label}</b><em>{have}<small>/{need}</small></em></span>'
            f'<span class="bar"><i class="{tone}" style="width:{p}%"></i></span></span>')


def ring(have, need, label, unit, invert=False, size=58):
    r = 22
    c = 2 * 3.14159 * r
    if invert:
        p, ok = (1.0 if have == 0 else 0.15), have == 0
    else:
        p, ok = min(1.0, have / need), have >= need
    tone = "#1f9d6b" if ok else "#e0a23a"
    dash = f"{c*p:.1f} {c:.1f}"
    mid = "&#10003;" if ok and invert else f"{have}"
    return f'''<div class="ring">
  <svg width="{size}" height="{size}" viewBox="0 0 52 52"><circle cx="26" cy="26" r="{r}" fill="none" stroke="#efede7" stroke-width="5"/>
  <circle cx="26" cy="26" r="{r}" fill="none" stroke="{tone}" stroke-width="5" stroke-linecap="round" stroke-dasharray="{dash}" transform="rotate(-90 26 26)"/>
  <text x="26" y="30" text-anchor="middle" class="rt">{mid}</text></svg>
  <div><b>{label}</b><span>{unit}</span></div></div>'''


STATUS_PILL = {"ready": ("ok", "Ready to raise"), "checks": ("warn", None), "runs": ("mute", None)}


def status_pill(r):
    s = r[11]
    if s == "ready":
        return '<span class="pill ok">Ready to raise</span>'
    if s == "checks":
        left = r[10] - r[9]
        return f'<span class="pill warn">Needs {left} more check{"s" if left != 1 else ""}</span>'
    left = 30 - r[7]
    return f'<span class="pill mute">Needs {left} more runs</span>'


# ---------- charts ----------
def history_chart(w=640, h=150):
    slot = w / len(DAYS)
    bw = slot * 0.58
    unit = 11
    base = 72
    parts = [f'<line x1="0" x2="{w}" y1="{base}" y2="{base}" stroke="#d6d3cb" stroke-width="1"/>']
    for g in (2, 4, 6):
        parts.append(f'<line x1="0" x2="{w}" y1="{base-g*unit}" y2="{base-g*unit}" stroke="#f0efea"/>')
        parts.append(f'<line x1="0" x2="{w}" y1="{base+g*unit}" y2="{base+g*unit}" stroke="#f0efea"/>')
    for i, d in enumerate(DAYS):
        x = i * slot + (slot - bw) / 2
        r, dr, rf = RAISED[i], DROPPED[i], REFUSED[i]
        tip = f"{d}: {r} raised, {dr} lowered, {rf} refused"
        if r:
            parts.append(f'<rect x="{x:.1f}" y="{base-r*unit:.1f}" width="{bw:.1f}" height="{r*unit-1:.1f}" rx="2.5" fill="#1f9d6b"><title>{tip}</title></rect>')
        if dr:
            parts.append(f'<rect x="{x:.1f}" y="{base+1:.1f}" width="{bw:.1f}" height="{dr*unit-1:.1f}" rx="2.5" fill="#c8546d"><title>{tip}</title></rect>')
        for k in range(rf):
            parts.append(f'<circle cx="{x+bw/2:.1f}" cy="{base - r*unit - 6 - k*7:.1f}" r="2.6" fill="#e0a23a"><title>{tip}</title></circle>')
        if i in (0, 7, 14, 18, 22, 29):
            anchor = "start" if i == 0 else ("end" if i == 29 else "middle")
            xx = x if i == 0 else (x + bw if i == 29 else x + bw / 2)
            parts.append(f'<text x="{xx:.1f}" y="{h-4}" text-anchor="{anchor}" class="ax">{"today" if i == 29 else d}</text>')
    parts.append(f'<text x="{w}" y="12" text-anchor="end" class="ax">up: raised</text>')
    parts.append(f'<text x="{w}" y="{base+6*unit+12}" text-anchor="end" class="ax">down: lowered</text>')
    return f'<svg class="hchart" viewBox="0 0 {w} {h}" width="100%" preserveAspectRatio="none" role="img" aria-label="Raises and drops, last 30 days">{"".join(parts)}</svg>'


def spark(values, color, w=120, h=28):
    mx = max(values) or 1
    step = w / (len(values) - 1)
    pts = " ".join(f"{i*step:.1f},{h-2-(v/mx)*(h-6):.1f}" for i, v in enumerate(values))
    area = f"0,{h} " + pts + f" {w},{h}"
    return f'<svg width="{w}" height="{h}" viewBox="0 0 {w} {h}"><polygon points="{area}" fill="{color}" opacity=".12"/><polyline points="{pts}" fill="none" stroke="{color}" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round"/></svg>'


def status_bar(height=14):
    segs = []
    for key, label, v in STATUS:
        segs.append(f'<a href="#" class="seg s-{key}" style="flex:{v} 0 0" title="{E(label)}: {v} — opens Requests kept to it"></a>')
    return f'<div class="sbar" style="height:{height}px">{"".join(segs)}</div>'


def kind_bar(calls, asked, refused):
    other = calls - asked - refused
    return (f'<div class="kbar"><i class="k-ask" style="flex:{asked} 0 0" title="{n(asked)} asked a person first"></i>'
            f'<i class="k-ref" style="flex:{max(refused, 0.0001)} 0 0;min-width:{3 if refused else 0}px" title="{refused} a person refused"></i>'
            f'<i class="k-oth" style="flex:{other} 0 0" title="{n(other)} other calls"></i></div>')


CELL = {"run": ("c-run", "Runs"), "wait": ("c-wait", "Waits"), "unsure": ("c-uns", "Waits, for now"), "after": ("c-aft", "Runs, reports after")}

# ---------- desktop sections ----------

def sidebar():
    items = [("Users", ""), ("Permissions", "")]
    return '''
<aside class="side">
  <div class="brand"><span class="logo">M</span><div><b>MishkaCMS</b><span><i class="dot ok"></i>ADMIN CONSOLE</span></div></div>
  <nav>
    <a class="ni">Users</a><a class="ni">Permissions</a>
    <div class="ns">PLUGINS</div>
    <a class="ni">Blog</a><a class="ni">Documents</a><a class="ni">File seller</a>
    <a class="ni act-parent">Automation</a>
    <div class="sub">
      <a>Overview</a><a>Workflows <em>1,620</em></a><a>Decisions <em class="am">61</em></a><a>Library</a>
      <a class="on">Autonomy levels</a>
    </div>
  </nav>
  <div class="health"><b><i class="dot warn"></i>2 issues</b><span>2 endpoints failing or switched off</span></div>
</aside>'''


def topbar():
    return '''
<header class="top">
  <div class="search">Search workflows, people, cards and runs…</div>
  <div class="tr">
    <a href="#" class="sitepick" title="Opens the site picker: All sites or one site"><svg width="14" height="14" viewBox="0 0 24 24"><circle cx="12" cy="12" r="9" fill="none" stroke="currentColor" stroke-width="1.8"/><path d="M3 12h18M12 3c3 3.5 3 14.5 0 18M12 3c-3 3.5-3 14.5 0 18" fill="none" stroke="currentColor" stroke-width="1.6"/></svg>All sites <span class="master">MASTER</span><svg width="10" height="10" viewBox="0 0 10 10"><path d="M2 3.5l3 3 3-3" fill="none" stroke="currentColor" stroke-width="1.5"/></svg></a>
    <span class="ib">&#9790;</span><span class="ib bell">&#9675;<i>7</i></span>
    <span class="me"><i>M</i>master@example.com</span>
  </div>
</header>'''


def page_head():
    return f'''
<div class="phead">
  <div>
    <div class="crumb">AUTOMATION · AUTONOMY LEVELS</div>
    <h1>Autonomy levels</h1>
    <p class="lead">How much each workflow may do without asking you. A level goes up only when you raise it, from what its runs show, and it drops by itself when runs start to fail.</p>
  </div>
  <div class="hact">
    <span class="live"><i class="dot ok pulse"></i>Live</span>
    <a href="#history" class="btn" title="Scrolls to History">History</a>
    <a href="#never" class="btn" title="Scrolls to Never allowed">Never allowed</a>
  </div>
</div>'''


def ladder():
    cards = []
    heights = {1: 206, 2: 230, 3: 254, 4: 278}
    for lv in (1, 2, 3, 4):
        name, rule, text = LEVEL[lv]
        c = LADDER[lv]
        riser = ""
        if lv < 4:
            riser = f'''<a href="#requests" class="riser r{lv}" title="Opens Requests kept to the move {lv} → {lv+1}">
          <svg width="26" height="18" viewBox="0 0 26 18"><path d="M2 15 C 9 15, 12 4, 22 4" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/><path d="M17 1.5 L22.5 4 L19 8.5" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"/></svg>
          <b>{MOVES[lv]}</b><span>ask {lv}→{lv+1}</span></a>'''
        cards.append(f'''
      <div class="stepwrap" style="height:{heights[lv]}px">
        <a href="#" class="step l{lv}" title="Opens Workflows kept to level {lv}">
          <div class="sh"><span class="mono">LEVEL {lv}</span>{stair_icon(lv, lv == 4)}</div>
          <div class="sn">{name}</div>
          <div class="sr">{rule}</div>
          <div class="st">{text}</div>
          <div class="sc"><b>{n(c)}</b><span>workflows</span><em>{pct(c, TOTAL)}%</em></div>
        </a>{riser}
      </div>''')
    strip = "".join(f'<i class="l{lv}" style="flex:{LADDER[lv]} 0 0" title="Level {lv}: {n(LADDER[lv])} workflows"></i>' for lv in (1, 2, 3, 4))
    return f'''
<section class="card ladder" id="levels">
  <div class="ch">
    <div><h2>The ladder</h2><p class="muted">{n(TOTAL)} workflows by the level they hold today. Press a level to see its workflows, an arrow to see who asks to climb.</p></div>
    <div class="chips">
      <a href="#history" class="chip ok" title="Opens History kept to Raised"><b>{MONTH["raised"]}</b> raised this month</a>
      <a href="#history" class="chip bad" title="Opens History kept to drops by themselves this month"><b>{MONTH["dropped_alone"]}</b> dropped by themselves</a>
      <a href="#requests" class="chip warn" title="Scrolls to Requests"><b>{ASKING}</b> ask to go up</a>
    </div>
  </div>
  <div class="stairs">{"".join(cards)}</div>
  <div class="strip">{strip}</div>
  <div class="rule">
    <span class="rl">The rule to go up</span>
    <span class="rp"><b>30</b> runs at the level</span>
    <span class="rp"><b>20</b> in a row finished well</span>
    <span class="rp"><b>3</b> days or more</span>
    <span class="rp"><b>0</b> failed in 7 days</span>
    <span class="rp bad"><b>3</b> failed in a row drop a level</span>
    <span class="rp"><b>30</b> days, then a request closes</span>
    <a href="#" class="lnk" title="Opens Settings › Plugins › Autonomy levels">Change the rule</a>
  </div>
</section>'''


def request_rows(compact=False):
    rows = []
    for i, r in enumerate(REQUESTS):
        (name, site, proj, by, at, a, b, runs, row, done, need, status, closes) = r
        sel = " cur" if name == "Publish product pages" else ""
        rows.append(f'''
      <a href="#panel" class="rq{sel}" title="Opens this request beside the list">
        <span class="rqn"><b>{E(name)}</b><span><em class="site">{site}</em> · {E(proj)} · {E(by)}, {at}</span></span>
        {move(a, b)}
        <span class="rqm">{meter("Runs", runs, 30)}{meter("In a row", row, 20)}{meter("Checks", done, need)}</span>
        <span class="rqs">{status_pill(r)}<em>closes {closes}</em></span>
      </a>''')
    return "".join(rows)


def requests_card():
    legend = "".join(
        f'<a href="#" class="lg" title="Opens Requests kept to {E(label)}"><i class="s-{k}"></i><b>{v}</b> {label.lower()}</a>'
        for k, label, v in STATUS)
    return f'''
<section class="card reqs" id="requests">
  <div class="ch">
    <div><h2>Asking to go up <span class="count">{ASKING}</span></h2><p class="muted">A person reads the evidence, then decides. The ready ones first, then the oldest.</p></div>
  </div>
  <div class="sumrow">
    <div class="sumbar">{status_bar()}<div class="legend">{legend}
      <a href="#" class="lg close" title="Opens Requests kept to the ones that close within 7 days"><i></i><b>{CLOSING}</b> close by themselves within 7 days</a></div></div>
    <div class="bymove">
      <span class="muted">By move</span>
      {"".join(f'<a href="#" class="bm" title="Opens Requests kept to {a} → {a+1}">{move(a, a+1)}<b>{MOVES[a]}</b></a>' for a in (1, 2, 3))}
    </div>
  </div>
  <div class="tools">
    <div class="sin">&#9906;&nbsp; Search a workflow…</div>
    <div class="sel">Site: All sites &#9662;</div>
    <div class="seg3"><a class="on">All {ASKING}</a><a>Ready 174</a><a>Needs checks 173</a><a>Needs runs 2</a></div>
  </div>
  <div class="rqh"><span>Workflow</span><span>Move</span><span>Evidence</span><span>Status</span></div>
  <div class="rqlist">{request_rows()}</div>
  <div class="foot"><span class="muted">Showing 1–8 of {ASKING} · 20 a page</span><a href="#" class="btn sm" title="Loads the next 20">Load more</a></div>
</section>'''


def panel(phone=False):
    checks = [
        ("ok", "Scope, and what stays out", "It reads and changes its own records only. Pages, payments and people stay out.", "Lena Fischer, today"),
        ("ok", "Failure modes, and how each is caught", "3 listed: a wrong match, a missing record, a timeout. Each stops the run and tells the owner.", "Lena Fischer, today"),
        ("no", "A tested undo", "Not on record yet. A way back that someone has really tried since the last change.", None),
    ]
    lines = []
    for tone, name, text, by in checks:
        mark = ('<span class="tick ok"><svg width="12" height="12" viewBox="0 0 12 12"><path d="M2.5 6.2l2.3 2.3 4.7-5" fill="none" stroke="#fff" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/></svg></span>'
                if tone == "ok" else
                '<span class="tick no"><svg width="12" height="12" viewBox="0 0 12 12"><path d="M3.5 3.5l5 5M8.5 3.5l-5 5" fill="none" stroke="#fff" stroke-width="1.9" stroke-linecap="round"/></svg></span>')
        act = ('<a href="#" class="mini" title="Opens the record window for this check">Check it</a>' if tone == "no"
               else '<a href="#" class="mini ghost" title="Takes this line off the record (asks first)">Take it off</a>')
        lines.append(f'''<div class="gl {tone}">{mark}<div><b>{name}</b><span>{text}</span>{f'<em>{by}</em>' if by else ''}</div>{act}</div>''')
    return f'''
<aside class="card panel{" ph" if phone else ""}" id="panel">
  <div class="pht">
    <span class="picon"><svg width="18" height="18" viewBox="0 0 24 24"><path d="M4 18l6-6 4 4 6-8" fill="none" stroke="#8a5a00" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/><path d="M15 8h5v5" fill="none" stroke="#8a5a00" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg></span>
    <div class="ptt"><span class="mono kick">ASKS TO GO UP · LOCAL-STORE</span><b>Publish product pages</b><span class="muted">Asked by Lena Fischer · 10 Dec 14:29 · Content</span></div>
    <div class="bigmove">{lvl_chip(2)}<span>›</span>{lvl_chip(3)}</div>
  </div>
  <blockquote>“It ran for weeks without a wrong action, and every card it asked was approved.”</blockquote>

  <div class="sect"><span>What we measured</span><em class="mono">site rule · 30 · 20 · 3 days</em></div>
  <div class="rings">
    {ring(24, 30, "24 of 30", "runs at level 2")}
    {ring(24, 20, "24 of 20", "in a row, well")}
    {ring(12, 3, "12 of 3", "days they spread over")}
    {ring(0, 0, "0 failed", "in the last 7 days", invert=True)}
  </div>

  <div class="sect"><span>Your checklist for level 3</span><em class="mono warn">2 of 3 on record</em></div>
  <div class="pbar"><i style="width:66.6%"></i></div>
  <div class="gate">{"".join(lines)}</div>

  <div class="ends"><span><b>If raised today</b> it holds level 3 until <b>12 Mar</b> (no end date on record: three months).</span><span>Unanswered, this request closes by itself on <b>9 Jan</b>.</span></div>
  <div class="pact">
    <span class="btn wide dis" title="Raise needs every line: 6 more runs and a tested undo">Raise to level 3 · needs 6 more runs</span>
    <div class="two">
      <a href="#" class="btn primary" title="Opens Raise anyway: a reason is required; kept in History with the missing lines">Raise anyway, with a reason</a>
      <a href="#" class="btn" title="Opens Refuse: asks why">Refuse</a>
    </div>
    <p class="muted sm">Every answer shows <b>Undo</b> for 30 seconds. A raise without full evidence is kept in History with your reason and the lines that were missing.</p>
  </div>
  <div class="plinks"><a href="#" title="Shows every number and all eight gate lines">Show details</a><a href="#" title="Opens Runs kept to this workflow">Its 24 runs</a><a href="#" title="Opens the workflow's Trust tab">Open the workflow</a></div>
</aside>'''


def history_card():
    chips = "".join(
        f'<a href="#" class="kc{" on" if k == "all" else ""} k-{k}" title="Opens History kept to {E(label)}">{label} <em>{n(v)}</em></a>'
        for k, label, v in LEDGER)
    rows = []
    for kind, wf, site, a, b, text, when, anyway in HISTORY:
        word = {"raised": "Raised", "dropped": "Lowered", "refused": "Refused"}[kind]
        title = (f"Raised from level {a} to level {b}" + (" without full evidence" if anyway else "")) if kind == "raised" else (
            f"Lowered from level {a} to level {b}" if kind == "dropped" else f"Asked for level {b}, refused")
        badge = lvl_chip(b if kind != "refused" else a)
        rows.append(f'''
      <div class="hr">
        <span class="hb h-{kind}">{badge}</span>
        <div class="hx"><div><span class="kp k-{kind}">{word}</span>{'<span class="kp k-anyway">anyway</span>' if anyway else ''}<b>{E(wf)}</b><span class="muted"> · {title}</span></div><span class="hy">{E(text)}</span></div>
        <span class="hs site">{site}</span>
        <span class="hw mono">{when}</span>
      </div>''')
    return f'''
<section class="card hist" id="history">
  <div class="ch">
    <div><h2>History</h2><p class="muted">Every raise, drop, refusal and answer taken back, newest first. Times in each site's zone.</p></div>
    <a href="#" class="btn" title="Writes a CSV of what is shown, in the background, then downloads it">&#8681; Export</a>
  </div>
  <div class="h30">
    <div class="h30l">
      <span class="mono kick">LAST 30 DAYS</span>
      <a href="#" class="big ok" title="Opens History kept to Raised"><b>53</b><span>raised</span>{spark(RAISED, "#1f9d6b")}</a>
      <a href="#" class="big bad" title="Opens History kept to Lowered"><b>28</b><span>lowered</span>{spark(DROPPED, "#c8546d")}</a>
      <a href="#" class="big warn" title="Opens History kept to Refused"><b>19</b><span>refused</span>{spark(REFUSED, "#e0a23a")}</a>
    </div>
    <div class="h30c">{history_chart()}</div>
  </div>
  <div class="tools"><div class="sin">&#9906;&nbsp; Search the history…</div><div class="kchips">{chips}</div></div>
  <div class="hlist">{"".join(rows)}</div>
  <div class="foot"><span class="muted">Showing 1–8 of 690 · 20 a page</span><a href="#" class="btn sm" title="Loads the next 20">Load more</a></div>
</section>'''


def how_card():
    head = "".join(f'<span class="mh">{lvl_chip(l, True)}</span>' for l in (1, 2, 3, 4))
    rows = []
    for key, name, eg, calls, asked, refused, cells in KINDS:
        cs = "".join(f'<span class="cell {CELL[c][0]}" title="{CELL[c][1]}">{CELL[c][1]}</span>' for c in cells)
        rows.append(f'''
      <a href="#" class="mr" title="Opens what counts as {E(name)}, with this month's numbers">
        <span class="mk"><b>{name}</b><em>{eg}</em></span>{cs}
        <span class="mm">{kind_bar(calls, asked, refused)}<em>{n(calls)} calls · <b class="a">{n(asked)}</b> asked{f' · <b class="r">{refused}</b> refused' if refused else ''}</em></span>
      </a>''')
    risks = "".join(f'<a href="#" class="rk" title="Opens this risk class: what it covers and its cards this month">&#9888; {name} <em>{n(v)}</em></a>' for _, name, v in RISKS)
    return f'''
<section class="card how" id="how">
  <div class="ch"><div><h2>How levels work</h2><p class="muted">The engine decides at run time from what a step does. A prompt cannot change it.</p></div></div>
  <div class="mx">
    <div class="mxh"><span class="mk"></span>{head}</div>
    {"".join(rows)}
  </div>
  <div class="klegend"><span><i class="k-ask"></i>asked a person first</span><span><i class="k-ref"></i>a person refused</span><span><i class="k-oth"></i>other calls</span></div>
  <div class="risks"><span class="rkl"><b>Risk classes</b><em>wait for a person at every level · cards this month</em></span><div>{risks}</div></div>
</section>'''


def never_box():
    rows = "".join(
        f'<a href="#" class="nr" title="Opens this rule: its last refusals and Lift this rule"><span class="mono">{E(p)}</span><em class="site dk">{s}</em><span class="nc">refused <b>{c}</b> time{"s" if c != 1 else ""} this month</span></a>'
        for s, p, c in RULES)
    return f'''
<section class="never" id="never">
  <div class="nh"><span><svg width="15" height="15" viewBox="0 0 24 24"><path d="M12 3l8 3v6c0 4.5-3.4 8.3-8 9-4.6-.7-8-4.5-8-9V6z" fill="none" stroke="currentColor" stroke-width="1.8"/></svg> Never allowed, at any level</span>
    <a href="#" class="btn inv sm" title="Opens the Add a rule form">+ Add a rule</a></div>
  <p>No workflow may run these, whatever a person or a prompt says. The engine checks them before every step.</p>
  <div class="nl">{rows}</div>
  <div class="nf"><span>Showing 5 of {RULE_COUNT} rules · most refused first</span><a href="#" title="Loads the next rules">Show more</a></div>
</section>'''


# ---------- phone ----------

def phone_page():
    steps = "".join(f'''
    <a href="#" class="pst l{lv}" style="margin-left:{(lv-1)*14}px"><span class="mono">L{lv}</span><b>{LEVEL[lv][0]}</b><em>{n(LADDER[lv])}</em>{stair_icon(lv, lv == 4)}</a>
    {f'<a href="#" class="pmv" style="margin-left:{(lv-1)*14+18}px">↗ <b>{MOVES[lv]}</b> ask {lv}→{lv+1}</a>' if lv < 4 else ''}''' for lv in (1, 2, 3, 4))
    reqs = "".join(f'''
    <a href="#" class="prq{" cur" if r[0]=="Publish product pages" else ""}"><div class="t"><b>{E(r[0])}</b>{move(r[5], r[6])}</div><span class="muted"><em class="site">{r[1]}</em> · {E(r[3])}</span>
      <div class="pm">{meter("Runs", r[7], 30)}{meter("Row", r[8], 20)}{meter("Checks", r[9], r[10])}</div>{status_pill(r)}</a>''' for r in REQUESTS[4:7])
    hist = "".join(f'''
    <div class="phr"><span class="hb h-{k}">{lvl_chip(b if k != "refused" else a, True)}</span><div><b>{E(w)}</b><span class="muted">{ {"raised":"Raised","dropped":"Lowered","refused":"Refused"}[k]} {a}→{b} · {when}</span></div></div>''' for k, w, s, a, b, t, when, anyway in HISTORY[1:5])
    return f'''
<div class="phone">
  <div class="pbar-top"><span class="hb">&#9776;</span><b>Autonomy levels</b><span class="pp">All sites</span></div>
  <div class="pscroll">
    <p class="lead sm">How much each workflow may do without asking you.</p>
    <div class="jump"><a class="on">Levels</a><a>Requests</a><a>History</a><a>Rules</a></div>
    <div class="chips"><a class="chip ok"><b>30</b> raised</a><a class="chip bad"><b>14</b> dropped</a><a class="chip warn"><b>349</b> ask</a></div>
    <div class="pstairs">{steps}</div>
    <div class="strip">{"".join(f'<i class="l{lv}" style="flex:{LADDER[lv]} 0 0"></i>' for lv in (1,2,3,4))}</div>
    <h3>Asking to go up <span class="count">349</span></h3>
    {status_bar(10)}
    <div class="legend sm">{"".join(f'<a class="lg"><i class="s-{k}"></i><b>{v}</b> {label.lower()}</a>' for k, label, v in STATUS)}<a class="lg close"><i></i><b>15</b> close in 7 days</a></div>
    <div class="sin">&#9906;&nbsp; Search a workflow…</div>
    {reqs}
    <a class="btn wide sm">Load more</a>
    <h3>History</h3>
    <div class="ph30">{history_chart(340, 150)}</div>
    <div class="p3"><span class="ok"><b>53</b> raised</span><span class="bad"><b>28</b> lowered</span><span class="warn"><b>19</b> refused</span></div>
    {hist}
    <a class="btn wide sm">Load more</a>
  </div>
</div>'''


def phone_sheet():
    return f'''
<div class="phone">
  <div class="pbar-top"><span class="hb">&#10005;</span><b>Request</b><span class="pp">local-store</span></div>
  <div class="pscroll sheet">{panel(phone=True)}</div>
</div>'''


def phone_kinds():
    out = []
    for key, name, eg, calls, asked, refused, cells in KINDS:
        short = {"run": "Runs", "wait": "Waits", "unsure": "Waits, for now", "after": "Reports after"}
        cs = "".join('<span class="cell %s">%d · %s</span>' % (CELL[c][0], l, short[c]) for l, c in zip((1, 2, 3, 4), cells))
        out.append('<div class="pk"><div class="t"><b>%s</b><em>%s calls · %s asked</em></div>%s<div class="pcells">%s</div></div>' % (name, n(calls), n(asked), kind_bar(calls, asked, refused), cs))
    return "".join(out)


def phone_never():
    return f'''
<div class="phone">
  <div class="pbar-top"><span class="hb">&#9776;</span><b>Autonomy levels</b><span class="pp">All sites</span></div>
  <div class="pscroll">
    <div class="jump"><a>Levels</a><a>Requests</a><a>History</a><a class="on">Rules</a></div>
    <h3>How levels work</h3>
    {phone_kinds()}
    <div class="risks sm">{"".join(f'<a class="rk">&#9888; {nm} <em>{n(v)}</em></a>' for _, nm, v in RISKS)}</div>
    {never_box()}
  </div>
</div>'''


CSS = r'''
:root{--bg:#f6f5f2;--ink:#17161a;--ink2:#3a382f;--mut:#6f6d68;--line:#ecebe6;--line2:#e4e2dc;--soft:#faf9f6;
--ok:#177a53;--ok2:#1f9d6b;--okbg:#edf7f1;--warn:#8a5a00;--warn2:#e0a23a;--warnbg:#fdf3dc;--bad:#a23a52;--bad2:#c8546d;--badbg:#fbeef1;
--ind:#4f4bcc;--ind2:#6d69e6;
--l1:#f6efe1;--l1b:#e8dbc0;--l1i:#7a5a1e;--l1s:#d9b878;
--l2:#e8f5ee;--l2b:#c6e6d3;--l2i:#177a53;--l2s:#4fb486;
--l3:#eeedfb;--l3b:#d3d1f3;--l3i:#4f4bcc;--l3s:#8b87ea;
--l4:#17161a;--l4s:#17161a}
*{box-sizing:border-box}
body{margin:0;background:#e9e7e1;font-family:Manrope,ui-sans-serif,system-ui,-apple-system,"Segoe UI",sans-serif;color:var(--ink);font-size:13px;line-height:1.45}
a{color:inherit;text-decoration:none}
.mono{font-family:"JetBrains Mono",ui-monospace,SFMono-Regular,Menlo,monospace}
.muted{color:var(--mut);font-weight:500}
.doc{max-width:1440px;margin:0 auto;padding:28px 0 18px}
.doc h1{font-family:"Space Grotesk",sans-serif;font-size:22px;margin:0 0 4px}
.doc p{margin:0;color:var(--mut);max-width:980px}
.label{font-family:"JetBrains Mono",monospace;font-size:11px;letter-spacing:.06em;color:#5c5a54;margin:28px auto 10px;max-width:1440px}
.dot{display:inline-block;width:7px;height:7px;border-radius:50%;margin-right:6px;vertical-align:1px}.dot.ok{background:var(--ok2)}.dot.warn{background:var(--warn2)}
/* frame */
.frame{width:1440px;margin:0 auto;display:flex;background:var(--bg);border-radius:14px;overflow:hidden;box-shadow:0 20px 60px rgba(30,28,24,.14)}
.side{width:232px;flex:none;background:#fff;border-right:1px solid var(--line);padding:16px 12px;display:flex;flex-direction:column;gap:14px}
.brand{display:flex;gap:10px;align-items:center;padding:4px 6px 14px;border-bottom:1px solid var(--line)}
.logo{width:36px;height:36px;border-radius:10px;border:1px solid var(--line);display:grid;place-items:center;font-family:"Space Grotesk";font-weight:700;color:var(--ind)}
.brand b{display:block;font-family:"Space Grotesk",sans-serif;font-size:16px}.brand span{font-size:9.5px;font-weight:700;color:var(--mut);letter-spacing:.05em}
nav{display:flex;flex-direction:column;gap:2px}.ni{padding:8px 12px;border-radius:10px;font-weight:600;color:var(--ink2)}
.ns{font-size:10px;font-weight:700;color:#9b988f;letter-spacing:.08em;padding:12px 12px 4px}
.act-parent{background:#eeedfb;color:var(--ind)}
.sub{display:flex;flex-direction:column;margin-left:14px;border-left:1px solid var(--line);padding-left:8px}
.sub a{padding:7px 10px;border-radius:9px;font-weight:600;color:var(--ink2);display:flex;justify-content:space-between}
.sub a em{font-style:normal;font-size:10.5px;background:#f0efea;border-radius:9px;padding:0 7px}.sub a em.am{background:var(--warnbg);color:var(--warn)}
.sub a.on{background:#eeedfb;color:var(--ind)}
.health{margin-top:auto;border:1px solid #f1e1bd;background:#fdf8ec;border-radius:12px;padding:10px 12px;font-size:11.5px}.health b{display:block;color:var(--warn)}.health span{color:#8a7a55}
.main{flex:1;min-width:0}
.top{height:58px;border-bottom:1px solid var(--line);display:flex;align-items:center;justify-content:space-between;padding:0 24px;background:#fbfaf8}
.search{width:360px;height:34px;border-radius:10px;background:#f0efea;color:#9b988f;display:flex;align-items:center;padding:0 14px;font-size:12.5px}
.tr{display:flex;gap:10px;align-items:center}
.sitepick{display:flex;gap:8px;align-items:center;height:34px;padding:0 12px;border:1px solid var(--line);border-radius:10px;background:#fff;font-weight:700;font-size:12.5px}
.master{background:var(--ink);color:#fff;font-size:9px;border-radius:6px;padding:2px 6px;letter-spacing:.05em}
.ib{width:34px;height:34px;border:1px solid var(--line);border-radius:10px;display:grid;place-items:center;background:#fff;position:relative}.bell i{position:absolute;top:-4px;right:-4px;background:var(--ind2);color:#fff;font-size:9px;font-style:normal;border-radius:8px;padding:0 4px}
.me{display:flex;gap:8px;align-items:center;border:1px solid var(--line);border-radius:20px;padding:3px 12px 3px 3px;background:#fff;font-weight:600;font-size:12.5px}.me i{width:28px;height:28px;border-radius:50%;background:var(--ind2);color:#fff;display:grid;place-items:center;font-style:normal;font-weight:700}
.content{padding:24px 28px 40px;display:flex;flex-direction:column;gap:16px}
.phead{display:flex;justify-content:space-between;align-items:flex-end;gap:20px}
.crumb{font-size:10.5px;font-weight:800;letter-spacing:.08em;color:var(--ind)}
h1{font-family:Newsreader,Georgia,serif;font-weight:500;font-size:34px;margin:4px 0 6px;letter-spacing:-.01em}
.lead{margin:0;color:#5f5c55;font-weight:500;max-width:720px}.lead.sm{font-size:12px}
.hact{display:flex;gap:8px;align-items:center}
.live{display:flex;align-items:center;border:1px solid var(--line);background:#fff;border-radius:10px;height:34px;padding:0 12px;font-weight:700;font-size:12px}
.pulse{box-shadow:0 0 0 4px rgba(31,157,107,.16)}
.btn{display:inline-flex;align-items:center;justify-content:center;gap:6px;height:34px;padding:0 14px;border-radius:10px;border:1px solid var(--line2);background:#fff;font-weight:700;font-size:12.5px;color:var(--ink2);white-space:nowrap;cursor:pointer}
.btn.sm{height:30px;font-size:12px;padding:0 12px}
.btn.primary{background:var(--ind2);border-color:var(--ind2);color:#fff;box-shadow:0 4px 14px rgba(109,105,230,.3)}
.btn.inv{background:#2a2830;color:#fff;border-color:#3a3842}
.btn.wide{width:100%}
.btn.dis{background:#f2f1ec;color:#8f8c84;border-style:dashed;cursor:not-allowed}
.card{background:#fff;border:1px solid var(--line);border-radius:18px;box-shadow:0 1px 2px rgba(30,28,24,.04);padding:20px}
.ch{display:flex;justify-content:space-between;align-items:flex-start;gap:16px;margin-bottom:14px}
h2{font-family:"Space Grotesk",sans-serif;font-size:16px;font-weight:600;margin:0 0 2px;letter-spacing:-.01em;display:flex;gap:8px;align-items:center}
h3{font-family:"Space Grotesk",sans-serif;font-size:15px;margin:18px 0 8px;display:flex;gap:8px;align-items:center}
.ch p{margin:0;font-size:12px}
.count{font-family:"JetBrains Mono",monospace;font-size:11px;background:var(--warnbg);color:var(--warn);border-radius:10px;padding:1px 8px}
.chips{display:flex;gap:6px;flex-wrap:wrap}
.chip{font-size:11px;font-weight:700;border-radius:20px;padding:4px 11px;white-space:nowrap}.chip b{font-family:"JetBrains Mono",monospace;margin-right:2px}
.chip.ok{background:var(--okbg);color:var(--ok)}.chip.bad{background:var(--badbg);color:var(--bad)}.chip.warn{background:var(--warnbg);color:var(--warn)}
/* level chips */
.lc{display:inline-grid;place-items:center;width:24px;height:24px;border-radius:8px;font-family:"JetBrains Mono",monospace;font-weight:700;font-size:12px;border:1px solid}
.lc.sm{width:20px;height:20px;border-radius:6px;font-size:11px}
.lc.l1{background:var(--l1);border-color:var(--l1b);color:var(--l1i)}.lc.l2{background:var(--l2);border-color:var(--l2b);color:var(--l2i)}
.lc.l3{background:var(--l3);border-color:var(--l3b);color:var(--l3i)}.lc.l4{background:var(--l4);border-color:var(--l4);color:#fff}
.move{display:inline-flex;align-items:center;gap:4px;color:#a8a5a0}
/* ladder */
.ladder{padding-bottom:16px;background:linear-gradient(180deg,#fff 0%,#fff 55%,#fbfaf7 100%)}
.stairs{display:grid;grid-template-columns:repeat(4,1fr);gap:18px;align-items:end;margin-top:6px}
.stepwrap{position:relative}
.step{position:absolute;inset:0;border-radius:18px;border:1px solid;padding:16px 18px;display:flex;flex-direction:column;transition:transform .15s}
.step:hover{transform:translateY(-3px)}
.step.l1{background:var(--l1);border-color:var(--l1b)}.step.l2{background:var(--l2);border-color:var(--l2b)}.step.l3{background:var(--l3);border-color:var(--l3b)}
.step.l4{background:radial-gradient(120% 90% at 100% 0%,#2c2a36 0%,#17161a 60%);border-color:#17161a;color:#fff}
.sh{display:flex;justify-content:space-between;align-items:center}.sh .mono{font-size:10.5px;font-weight:700;letter-spacing:.06em;color:#5c5a54}.l4 .sh .mono{color:#b3b0a8}
.stair .on{fill:var(--ink)}.stair .off{fill:rgba(23,22,26,.12)}
.step.l1 .stair .on{fill:var(--l1s)}.step.l2 .stair .on{fill:var(--l2s)}.step.l3 .stair .on{fill:var(--l3s)}
.stair.dk .on{fill:#fff}.stair.dk .off{fill:rgba(255,255,255,.2)}
.sn{font-family:"Space Grotesk",sans-serif;font-size:20px;font-weight:600;margin-top:8px}
.sr{font-size:12px;font-weight:800;margin-top:1px}
.l1 .sr{color:var(--l1i)}.l2 .sr{color:var(--l2i)}.l3 .sr{color:var(--l3i)}.l4 .sr{color:#c9c6ff}
.st{font-size:11.5px;color:#5c5a54;margin-top:4px;font-weight:500}.l4 .st{color:#b3b0a8}
.sc{margin-top:auto;display:flex;align-items:baseline;gap:6px}
.sc b{font-family:"Space Grotesk",sans-serif;font-size:36px;font-weight:600;letter-spacing:-.02em;line-height:1}
.sc span{font-size:11.5px;color:#5c5a54;font-weight:600}.l4 .sc span{color:#b3b0a8}
.sc em{margin-left:auto;font-style:normal;font-family:"JetBrains Mono",monospace;font-size:11px;font-weight:700;border-radius:8px;padding:2px 7px;background:rgba(255,255,255,.7)}
.l4 .sc em{background:rgba(255,255,255,.12)}
.riser{position:absolute;right:-50px;top:-30px;z-index:2;display:flex;align-items:center;gap:5px;background:#fff;border:1px solid var(--line2);border-radius:20px;padding:3px 10px 3px 6px;box-shadow:0 4px 14px rgba(30,28,24,.08);font-size:11px;white-space:nowrap}
.riser b{font-family:"JetBrains Mono",monospace;color:var(--warn)}.riser span{color:var(--mut);font-weight:600}
.riser.r1{color:var(--l2s)}.riser.r2{color:var(--l3s)}.riser.r3{color:var(--ink)}
.strip{display:flex;height:8px;border-radius:6px;overflow:hidden;margin-top:14px;gap:2px}
.strip i{display:block}.strip .l1{background:var(--l1s)}.strip .l2{background:var(--l2s)}.strip .l3{background:var(--l3s)}.strip .l4{background:var(--l4)}
.rule{display:flex;flex-wrap:wrap;align-items:center;gap:6px;margin-top:14px;padding-top:12px;border-top:1px dashed var(--line2)}
.rl{font-size:11px;font-weight:800;color:var(--ink2);margin-right:4px}
.rp{font-size:11.5px;font-weight:600;color:#5c5a54;background:var(--soft);border:1px solid var(--line);border-radius:20px;padding:3px 10px}
.rp b{font-family:"JetBrains Mono",monospace;color:var(--ink)}.rp.bad{background:var(--badbg);border-color:#f0d5dc;color:var(--bad)}.rp.bad b{color:var(--bad)}
.lnk{margin-left:auto;font-weight:800;color:var(--ind);font-size:12px}
/* grid */
.row2{display:grid;grid-template-columns:minmax(0,1.5fr) minmax(0,1fr);gap:16px;align-items:start}
.col{display:flex;flex-direction:column;gap:16px}
/* requests */
.sumrow{display:flex;gap:18px;align-items:flex-start;padding:12px 14px;background:var(--soft);border:1px solid var(--line);border-radius:14px;margin-bottom:12px}
.sumbar{flex:1}
.sbar{display:flex;gap:2px;border-radius:7px;overflow:hidden}
.seg{display:block}.s-ready{background:var(--ok2)}.s-checks{background:var(--warn2)}.s-runs{background:#b8b4a9}
.legend{display:flex;flex-wrap:wrap;gap:4px 14px;margin-top:8px}.legend.sm{gap:2px 10px;margin:6px 0 10px}
.lg{display:flex;align-items:center;gap:6px;font-size:11.5px;font-weight:600;color:#5c5a54}.lg b{font-family:"JetBrains Mono",monospace;color:var(--ink)}
.lg i{width:9px;height:9px;border-radius:3px;display:inline-block}
.lg.close i{background:#fff;border:2px solid var(--bad2)}.lg.close b{color:var(--bad)}
.bymove{display:flex;flex-direction:column;gap:5px;font-size:11px}
.bm{display:flex;align-items:center;gap:8px;justify-content:space-between}.bm b{font-family:"JetBrains Mono",monospace;font-size:12px}
.tools{display:flex;gap:8px;align-items:center;margin-bottom:10px;flex-wrap:wrap}
.sin{flex:1;min-width:180px;height:34px;border:1px solid var(--line2);border-radius:10px;display:flex;align-items:center;padding:0 12px;color:#9b988f;font-size:12.5px;background:#fff}
.sel{height:34px;border:1px solid var(--line2);border-radius:10px;display:flex;align-items:center;padding:0 12px;font-weight:600;font-size:12px}
.seg3{display:flex;background:#f2f1ec;border-radius:10px;padding:3px}.seg3 a{padding:5px 10px;border-radius:8px;font-size:11.5px;font-weight:700;color:#6f6d68}.seg3 a.on{background:#fff;color:var(--ink);box-shadow:0 1px 2px rgba(0,0,0,.06)}
.rqh,.rq{display:grid;grid-template-columns:minmax(0,1.35fr) 66px minmax(0,1.9fr) 128px;gap:12px;align-items:center}
.rqh{font-size:10.5px;font-weight:700;color:#9b988f;letter-spacing:.04em;text-transform:uppercase;padding:0 12px 6px}
.rqlist{display:flex;flex-direction:column;gap:6px}
.rq{border:1px solid var(--line);border-radius:13px;padding:10px 12px;transition:border-color .15s,background .15s}
.rq:hover{border-color:#d3d1f3;background:#fcfcff}
.rq.cur{border-color:#b9b6f0;background:#f7f6ff;box-shadow:inset 3px 0 0 var(--ind2)}
.rqn{display:flex;flex-direction:column;min-width:0}.rqn b{font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}.rqn span{font-size:11px;color:var(--mut);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.site{font-style:normal;font-weight:700;color:#5c5a54;background:#f2f1ec;border-radius:6px;padding:0 6px;font-size:10.5px}
.site.dk{background:#2a2830;color:#b3b0a8}
.rqm{display:grid;grid-template-columns:repeat(3,1fr);gap:10px}
.meter{display:flex;flex-direction:column;gap:3px;min-width:0}
.mt{display:flex;justify-content:space-between;font-size:10.5px;gap:4px;white-space:nowrap}.mt em small{color:#a8a5a0;font-size:9.5px}.mt b{font-weight:700;color:#5c5a54}.mt em{font-style:normal;font-family:"JetBrains Mono",monospace;font-size:10px;color:var(--ink2)}
.bar{height:5px;border-radius:4px;background:#efede7;overflow:hidden;display:block}.bar i{display:block;height:100%;border-radius:4px}
.bar i.ok{background:var(--ok2)}.bar i.warn{background:var(--warn2)}
.rqs{display:flex;flex-direction:column;align-items:flex-start;gap:3px}.rqs em{font-style:normal;font-size:10.5px;color:#9b988f}
.pill{font-size:10.5px;font-weight:800;border-radius:20px;padding:3px 9px;white-space:nowrap}
.pill.ok{background:var(--okbg);color:var(--ok)}.pill.warn{background:var(--warnbg);color:var(--warn)}.pill.mute{background:#f2f1ec;color:#5c5a54}
.foot{display:flex;justify-content:space-between;align-items:center;margin-top:12px;font-size:11.5px}
/* panel */
.panel{position:sticky;top:16px;padding:18px}
.pht{display:flex;gap:12px;align-items:flex-start}
.picon{width:40px;height:40px;border-radius:12px;background:var(--warnbg);display:grid;place-items:center;flex:none}
.ptt{flex:1;display:flex;flex-direction:column;min-width:0}.ptt b{font-family:"Space Grotesk",sans-serif;font-size:17px;margin:1px 0}.ptt .muted{font-size:11.5px}
.kick{font-size:10px;font-weight:700;letter-spacing:.07em;color:#8f8c84}
.bigmove{display:flex;align-items:center;gap:6px;font-weight:700;color:#a8a5a0}.bigmove .lc{width:30px;height:30px;font-size:14px;border-radius:9px}
blockquote{margin:12px 0 4px;padding:10px 12px;border-left:3px solid var(--l3s);background:#faf9ff;border-radius:0 10px 10px 0;font-size:12px;color:var(--ink2);font-weight:500}
.sect{display:flex;justify-content:space-between;align-items:center;margin:16px 0 8px;font-size:11.5px;font-weight:800;color:var(--ink2)}
.sect em{font-style:normal;font-size:10.5px;color:#8f8c84}.sect em.warn{color:var(--warn)}
.rings{display:grid;grid-template-columns:repeat(2,1fr);gap:8px}
.ring{display:flex;align-items:center;gap:10px;border:1px solid var(--line);border-radius:12px;padding:6px 10px 6px 6px;background:var(--soft)}
.ring b{display:block;font-size:12.5px}.ring span{font-size:11px;color:var(--mut);font-weight:500}
.rt{font-family:"JetBrains Mono",monospace;font-size:12px;font-weight:700;fill:var(--ink)}
.pbar{height:7px;border-radius:5px;background:#efede7;overflow:hidden}.pbar i{display:block;height:100%;background:linear-gradient(90deg,#e0a23a,#eab45a);border-radius:5px}
.gate{display:flex;flex-direction:column;gap:6px;margin-top:10px}
.gl{display:flex;gap:10px;align-items:flex-start;border:1px solid var(--line);border-radius:12px;padding:9px 10px}
.gl.no{background:#fdf6f7;border-color:#f0d5dc}
.gl div{flex:1;display:flex;flex-direction:column}.gl b{font-size:12.5px}.gl span{font-size:11.5px;color:#5c5a54}.gl em{font-style:normal;font-size:10.5px;color:#9b988f;margin-top:2px}
.tick{width:20px;height:20px;border-radius:50%;display:grid;place-items:center;flex:none;margin-top:1px}.tick.ok{background:var(--ok2)}.tick.no{background:var(--bad2)}
.mini{font-size:11px;font-weight:800;color:var(--ind);border:1px solid #d3d1f3;border-radius:8px;padding:4px 9px;white-space:nowrap;background:#fff}
.mini.ghost{color:#8f8c84;border-color:var(--line)}
.ends{display:flex;flex-direction:column;gap:3px;margin:14px 0 10px;padding:10px 12px;border-radius:12px;background:#f7f6ff;border:1px solid #e4e2f7;font-size:11.5px;color:#4a4760}
.pact{display:flex;flex-direction:column;gap:8px}.two{display:grid;grid-template-columns:1.4fr 1fr;gap:8px}
.pact p{margin:2px 0 0;font-size:11px}
.plinks{display:flex;gap:14px;margin-top:12px;padding-top:10px;border-top:1px solid var(--line)}.plinks a{font-size:12px;font-weight:800;color:var(--ind)}
/* history */
.h30{display:grid;grid-template-columns:170px 1fr;gap:16px;padding:12px 14px;border:1px solid var(--line);border-radius:14px;background:var(--soft);margin-bottom:12px}
.h30l{display:flex;flex-direction:column;gap:6px}
.big{display:grid;grid-template-columns:auto 1fr;grid-template-rows:auto auto;column-gap:8px;align-items:baseline}
.big b{font-family:"Space Grotesk",sans-serif;font-size:22px;line-height:1}.big span{font-size:11.5px;font-weight:700}.big svg{grid-column:1/3;margin-top:2px}
.big.ok b,.big.ok span{color:var(--ok)}.big.bad b,.big.bad span{color:var(--bad)}.big.warn b,.big.warn span{color:var(--warn)}
.hchart{height:170px}.ax{font-family:"JetBrains Mono",monospace;font-size:9.5px;fill:#9b988f}
.kchips{display:flex;gap:4px;flex-wrap:wrap}
.kc{font-size:11.5px;font-weight:700;color:#5c5a54;border:1px solid var(--line);border-radius:9px;padding:5px 9px;background:#fff}
.kc em{font-style:normal;font-family:"JetBrains Mono",monospace;font-size:10px;margin-left:3px;color:#9b988f}
.kc.on{background:var(--ink);color:#fff;border-color:var(--ink)}.kc.on em{color:#b3b0a8}
.kc.k-raised em{color:var(--ok)}.kc.k-dropped em{color:var(--bad)}.kc.k-refused em{color:var(--warn)}
.hlist{display:flex;flex-direction:column}
.hr{display:grid;grid-template-columns:38px minmax(0,1fr) 96px 96px;gap:10px;align-items:center;padding:10px 4px;border-bottom:1px solid #f2f1ec}
.hb{width:34px;height:34px;border-radius:50%;display:grid;place-items:center}
.hb.h-raised{background:var(--okbg)}.hb.h-dropped{background:var(--badbg)}.hb.h-refused{background:var(--warnbg)}
.hx{min-width:0}.hx>div{display:flex;gap:6px;align-items:center;white-space:nowrap;overflow:hidden}.hx b{font-size:12.5px}.hx .muted{font-size:12px;overflow:hidden;text-overflow:ellipsis}
.hy{display:block;font-size:11.5px;color:#5c5a54;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-top:1px}
.kp{font-size:9.5px;font-weight:800;border-radius:6px;padding:1px 6px;text-transform:uppercase;letter-spacing:.04em}
.kp.k-raised{background:var(--okbg);color:var(--ok)}.kp.k-dropped{background:var(--badbg);color:var(--bad)}.kp.k-refused{background:var(--warnbg);color:var(--warn)}.kp.k-anyway{background:#eeedfb;color:var(--ind)}
.hs{justify-self:start}.hw{font-size:10.5px;color:#8f8c84;text-align:right}
/* how */
.mx{display:flex;flex-direction:column;gap:6px}
.mxh,.mr{display:grid;grid-template-columns:minmax(0,1fr) repeat(4,54px);gap:5px;align-items:center}.mr .mm{grid-column:1/-1;flex-direction:row;align-items:center;gap:8px;margin-top:2px}.mr .mm .kbar{flex:1}.mxh .mm{display:none}
.mxh{font-size:10.5px;padding:0 0 2px}.mh{display:grid;place-items:center}
.mr{border:1px solid var(--line);border-radius:12px;padding:7px 8px}
.mr:hover{border-color:#d3d1f3}
.mk{display:flex;flex-direction:column;min-width:0}.mk b{font-size:12px}.mk em{font-style:normal;font-size:10.5px;color:#8f8c84;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.cell{font-size:9.5px;font-weight:800;text-align:center;border-radius:7px;padding:6px 2px;line-height:1.15}
.c-run{background:var(--okbg);color:var(--ok)}.c-wait{background:var(--warnbg);color:var(--warn)}.c-uns{background:#fdf3dc;color:var(--warn);border:1px dashed #e8c77f}.c-aft{background:var(--ink);color:#fff}
.mm{display:flex;flex-direction:column;gap:3px;min-width:0}.mm em{font-style:normal;font-size:10px;color:#8f8c84;white-space:nowrap}.mm em .a{color:var(--warn)}.mm em .r{color:var(--bad)}
.kbar{display:flex;height:7px;border-radius:4px;overflow:hidden;gap:1px;background:#efede7}
.kbar i{display:block}.k-ask{background:var(--warn2)}.k-ref{background:var(--bad2)}.k-oth{background:#d9d6ce}
.klegend{display:flex;gap:12px;margin:8px 0 0;font-size:10.5px;color:#8f8c84;font-weight:600}.klegend i{display:inline-block;width:8px;height:8px;border-radius:2px;margin-right:4px}
.risks{display:flex;flex-direction:column;gap:6px;margin-top:12px;padding:10px 12px;border-radius:12px;background:#fdf8f8;border:1px solid #f0d5dc}
.risks.sm{margin:10px 0}
.rkl b{font-size:12px;color:var(--bad);margin-right:6px}.rkl em{font-style:normal;font-size:10.5px;color:#8f8c84}
.risks>div{display:flex;gap:5px;flex-wrap:wrap}.risks.sm{flex-direction:row;flex-wrap:wrap}
.rk{font-size:11px;font-weight:700;color:var(--bad);background:#fff;border:1px solid #f0d5dc;border-radius:20px;padding:3px 9px}.rk em{font-style:normal;font-family:"JetBrains Mono",monospace;color:#5c5a54;margin-left:2px}
/* never */
.never{background:radial-gradient(140% 100% at 100% 0%,#26242e 0%,#17161a 55%);color:#fff;border-radius:18px;padding:18px}
.nh{display:flex;justify-content:space-between;align-items:center}.nh>span{display:flex;gap:8px;align-items:center;font-family:"Space Grotesk",sans-serif;font-weight:600;font-size:15px}
.never p{margin:6px 0 12px;font-size:11.5px;color:#b3b0a8}
.nl{display:flex;flex-direction:column;gap:5px}
.nr{display:grid;grid-template-columns:minmax(0,1fr) auto;gap:2px 10px;align-items:center;border:1px solid #2f2d36;background:#1e1d23;border-radius:10px;padding:8px 10px}
.nr:hover{border-color:#4a4757}
.nr .mono{font-size:11.5px;color:#e5c07b;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.nc{font-family:"JetBrains Mono",monospace;font-size:10.5px;color:#8f8c84;white-space:nowrap;grid-column:1/-1}.nc b{color:#f0a3b4}
.nf{display:flex;justify-content:space-between;margin-top:10px;font-size:11px;color:#8f8c84}.nf a{color:#c9c6ff;font-weight:800}
/* phone */
.phones{display:flex;gap:28px;justify-content:center;max-width:1440px;margin:0 auto 60px;flex-wrap:wrap;align-items:flex-start}
.phone{width:390px;height:844px;border-radius:44px;background:var(--bg);border:10px solid #17161a;overflow:hidden;display:flex;flex-direction:column;box-shadow:0 20px 60px rgba(30,28,24,.18)}
.pbar-top{height:56px;flex:none;display:flex;align-items:center;gap:10px;padding:14px 16px 0;background:#fbfaf8;border-bottom:1px solid var(--line)}
.pbar-top b{flex:1;font-family:"Space Grotesk",sans-serif;font-size:15px}.pbar-top .hb{width:32px;height:32px;border:1px solid var(--line);border-radius:10px;background:#fff;font-size:13px}
.pp{font-size:11px;font-weight:700;border:1px solid var(--line);border-radius:9px;padding:4px 8px;background:#fff}
.pscroll{flex:1;overflow:hidden;padding:12px 14px}
.jump{position:relative;display:flex;gap:4px;background:#fff;border:1px solid var(--line);border-radius:12px;padding:3px;margin:10px 0}
.jump a{flex:1;text-align:center;font-size:11.5px;font-weight:700;color:var(--mut);padding:6px 0;border-radius:9px}.jump a.on{background:var(--ink);color:#fff}
.pstairs{display:flex;flex-direction:column;gap:4px;margin:10px 0 0}
.pst{display:flex;align-items:center;gap:8px;border:1px solid;border-radius:12px;padding:8px 12px}
.pst.l1{background:var(--l1);border-color:var(--l1b)}.pst.l2{background:var(--l2);border-color:var(--l2b)}.pst.l3{background:var(--l3);border-color:var(--l3b)}.pst.l4{background:var(--l4);color:#fff;border-color:var(--l4)}
.pst .mono{font-size:10.5px;font-weight:700;color:#8f8c84}.pst b{flex:1;font-size:13px}.pst em{font-style:normal;font-family:"Space Grotesk",sans-serif;font-size:20px;font-weight:600}
.pst.l1 .stair .on{fill:var(--l1s)}.pst.l2 .stair .on{fill:var(--l2s)}.pst.l3 .stair .on{fill:var(--l3s)}
.pmv{font-size:10.5px;color:var(--mut);font-weight:600}.pmv b{font-family:"JetBrains Mono",monospace;color:var(--warn)}
.prq{display:block;background:#fff;border:1px solid var(--line);border-radius:13px;padding:10px 12px;margin-bottom:6px}
.prq.cur{border-color:#b9b6f0;box-shadow:inset 3px 0 0 var(--ind2)}
.prq .t{display:flex;justify-content:space-between;gap:8px;align-items:center}.prq .t b{font-size:12.5px}.prq>.muted{display:block;font-size:11px;margin:2px 0 6px}
.pm{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-bottom:6px}
.ph30 .hchart{height:120px}.ph30{background:#fff;border:1px solid var(--line);border-radius:12px;padding:8px}
.p3{display:flex;gap:12px;margin:6px 0 8px;font-size:11.5px;font-weight:700}.p3 b{font-family:"Space Grotesk",sans-serif;font-size:16px}.p3 .ok{color:var(--ok)}.p3 .bad{color:var(--bad)}.p3 .warn{color:var(--warn)}
.phr{display:flex;gap:10px;align-items:center;padding:7px 0;border-bottom:1px solid #efede7}.phr b{display:block;font-size:12px}.phr .muted{font-size:11px}.phr .hb{width:30px;height:30px;flex:none}
.sheet{padding:0}.panel.ph{position:static;border:none;border-radius:0;box-shadow:none;padding:14px}
.panel.ph .two{grid-template-columns:1fr}
.pk{background:#fff;border:1px solid var(--line);border-radius:12px;padding:8px 10px;margin-bottom:6px}.pk .t{display:flex;justify-content:space-between;font-size:12px;margin-bottom:5px}.pk .t em{font-style:normal;font-size:10.5px;color:#8f8c84}
.pcells{display:grid;grid-template-columns:repeat(4,1fr);gap:3px;margin-top:6px}.pcells .cell{font-size:9px;padding:4px 2px}
.phone .never{padding:14px}
.notes{max-width:1440px;margin:0 auto 80px;display:grid;grid-template-columns:1fr 1fr;gap:16px}
.notes .card h2{margin-bottom:8px}.notes ul{margin:0;padding-left:18px;font-size:12px;color:var(--ink2)}.notes li{margin:3px 0}
.notes code{font-family:"JetBrains Mono",monospace;font-size:11px;background:#f2f1ec;border-radius:5px;padding:0 4px}
'''


def build():
    desktop = f'''
<div class="frame">
  {sidebar()}
  <div class="main">
    {topbar()}
    <div class="content">
      {page_head()}
      {ladder()}
      <div class="row2">
        {requests_card()}
        {panel()}
      </div>
      <div class="row2">
        {history_card()}
        <div class="col">{how_card()}{never_box()}</div>
      </div>
    </div>
  </div>
</div>'''
    notes = '''
<div class="notes">
  <section class="card"><h2>What every press opens (phase 2 wires each one)</h2><ul>
    <li>A level card: Workflows kept to that level (<code>Routes.workflows_path(level: n)</code>).</li>
    <li>An arrow between levels, or "By move": Requests kept to that move (a new <code>move</code> filter on the Requests table).</li>
    <li>"30 raised this month" / "14 dropped by themselves": History at <code>?kind=raised</code> / <code>?kind=dropped&amp;by_itself=this_month</code>.</li>
    <li>"349 ask to go up", a status segment or legend: Requests kept to that status (Ready, Needs checks, Needs runs, Closes within 7 days).</li>
    <li>"Change the rule": Settings, Plugins, Autonomy levels.</li>
    <li>A request row: its panel beside the list (a sheet on a phone). Check it, Take it off, Raise, Raise anyway with a reason, Refuse, Undo, Show details, Its runs, Open the workflow.</li>
    <li>History: the 30-day numbers keep History to that kind; Search and the kind chips are the gervaz filters; Export writes the CSV in the background.</li>
    <li>How levels work: a row opens its drawer (what counts, this month); a risk class opens its drawer.</li>
    <li>Never allowed: a rule opens its drawer with Lift this rule; "+ Add a rule" opens the form; "Show more" pages the rules.</li>
  </ul></section>
  <section class="card"><h2>Where each number comes from (read on 2026-12-12, All sites)</h2><ul>
    <li>Ladder 335 / 853 / 338 / 94 = 1,620 workflows not archived: <code>Page.head/1</code>, one aggregate.</li>
    <li>349 open requests; by move 73 / 197 / 79: one grouped count of open level cards.</li>
    <li>Status 174 ready / 173 need checks / 2 need runs; 15 close within 7 days: open level cards with the workflows' evidence.</li>
    <li>This month 30 raised, 14 dropped by themselves: <code>Page.ledger_counts/2</code>. Last 30 days 53 raised, 28 lowered, 19 refused, by day: one grouped read of <code>LevelChange</code>.</li>
    <li>History chips 690 / 592 / 68 / 29 / 1 / 0 / 0: every entry except "created".</li>
    <li>How levels work, this month: step calls by kind, asked a person, refused (<code>Rules.month/2</code>); risk-class cards this month.</li>
    <li>Never allowed: 18 rules, each with its refusals this month (<code>refused_since</code>).</li>
    <li>The opened request: Publish product pages (local-store), 24 runs over 12 days, 24 in a row, 0 failed, scope and failure modes on record, no tested undo.</li>
  </ul></section>
</div>'''
    page = f'''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Autonomy levels v2 · mockup</title>
<style>{CSS}</style></head>
<body>
<div class="doc"><h1>Autonomy levels, v2 mockup</h1>
<p>One page, no tabs: the ladder, the requests with one request open beside them, History with its last 30 days, How levels work and Never allowed. Every number is a real read of the local CMS (All sites, master view, 12 Dec 2026). No budgets, no bots, no spend. Desktop 1440 first, then the phone at 390.</p></div>
<div class="label">DESKTOP · 1440 · ALL SITES, MASTER</div>
{desktop}
<div class="label">PHONE · 390 · THE PAGE, A REQUEST OPENED AS A SHEET, AND THE RULES PART</div>
<div class="phones">{phone_page()}{phone_sheet()}{phone_never()}</div>
{notes}
</body></html>'''
    with open(OUT, "w") as f:
        f.write(page)


build()
