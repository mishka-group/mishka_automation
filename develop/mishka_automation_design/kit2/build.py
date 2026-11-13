"""Assemble the pages of the Mishka Automation canvas (kit 2).

Usage: python3 build.py [--only Name ...]

pages/<Name>.page holds one page: @@meta, @@head, @@actions, @@main, @@js and, when needed, @@style and @@h1.
shell.html is the admin chrome with the overlays (form, drawer, confirm, toasts), runtime.js the shared
behaviour (clock, shared store, menu, forms), data.js plus data/*.js the one sample world.
Output: ../project2/<Name>.dc.html and ../preview/app.html (every page in one file, for local checks).
"""
import json, pathlib, re, sys

KIT = pathlib.Path(__file__).resolve().parent
ROOT = KIT.parent
OUT = ROOT / "project2"
ICONS = json.loads((KIT / "icons.json").read_text())
MACROS = json.loads((KIT / "macros.json").read_text())
MACROS.update({
    "$skel": "border-radius: 7px; background: linear-gradient(90deg,#efeeea 0,#f8f7f4 50%,#efeeea 100%); background-size: 480px 100%; animation: mk-shimmer 1.2s linear infinite",
    "$runbar": "background-image: repeating-linear-gradient(45deg, rgba(255,255,255,0.28) 0, rgba(255,255,255,0.28) 6px, transparent 6px, transparent 12px); background-size: 24px 24px; animation: mk-stripes .9s linear infinite",
    "$utab": "display: inline-flex; align-items: center; gap: 7px; border: none; background: transparent; padding: 10px 13px 11px; font-size: 13px; cursor: pointer",
    "$empty": "display: flex; flex-direction: column; align-items: center; text-align: center; gap: 6px; padding: 38px 20px",
})
MENU = [
    ["overview", "Overview", "Main", "", False, [["control", "Control room", "Control"]]],
    ["workflows", "Workflows", "Workflows", "workflows", False, [["runs", "Runs", "Runs"], ["templates", "Templates", "Templates"]]],
    ["decisions", "Decisions", "Decisions", "waiting", True, []],
    ["bots", "Bots", "Bots", "12", False, []],
    ["library", "Library", "Library", "", False, [["hub", "MCP hub", "Hub"], ["knowledge", "Knowledge", "Knowledge"]]],
    ["trust", "Trust and budgets", "Trust", "", False, [["checks", "Checks and learning", "Checks"], ["evals", "Evals", "Evals"]]],
    ["agents", "Coding agents", "Agents", "", False, []],
    ["people", "People", "People", "", False, []],
    ["settings", "Settings", "Settings", "", False, []],
]
SVG = '<svg width="{s}" height="{s}" viewBox="0 0 24 24" aria-hidden="true" style="fill: none; stroke: currentColor; stroke-width: {w}; stroke-linecap: round; stroke-linejoin: round; flex: none"><path d="{d}"></path></svg>'
SEG = ('<div style="$seg"><sc-for list="{{%s}}" as="s" hint-placeholder-count="3"><button type="button" onClick="{{s.pick}}" aria-pressed="{{s.on}}" style="border: none; cursor: pointer; border-radius: 7px; padding: 0 12px; height: 28px; background: {{s.bg}}; color: {{s.fg}}; font-size: 11.5px; font-weight: 700; white-space: nowrap; display: flex; align-items: center; gap: 6px; box-shadow: {{s.sh}}; transition: background .15s">{{s.label}}'
       '<sc-if value="{{s.hasN}}" hint-placeholder-val="{{false}}"><span style="border-radius: 20px; padding: 0 6px; background: {{s.nBg}}; color: {{s.nFg}}; font-size: 10px; font-weight: 800">{{s.n}}</span></sc-if></button></sc-for></div>')
UTABS = ('<div role="tablist" style="display: flex; flex-wrap: wrap; gap: 2px; border-bottom: 1px solid #ecebe6"><sc-for list="{{%s}}" as="s" hint-placeholder-count="5"><button type="button" role="tab" aria-selected="{{s.on}}" onClick="{{s.pick}}" style="$utab; border-bottom: 2px solid {{s.line}}; margin-bottom: -1px; font-weight: {{s.fw}}; color: {{s.fg}}">{{s.label}}'
         '<sc-if value="{{s.hasN}}" hint-placeholder-val="{{false}}"><span style="border-radius: 20px; padding: 0 7px; background: {{s.nBg}}; color: {{s.nFg}}; font-size: 10.5px; font-weight: 800">{{s.n}}</span></sc-if></button></sc-for></div>')

TICK = '<sc-if value="{{%(e)s}}" hint-placeholder-val="{{true}}"><span data-k="a" style="display: inline-block; animation: mk-tick .32s">{{%(v)s}}</span></sc-if><sc-if value="{{%(o)s}}" hint-placeholder-val="{{false}}"><span data-k="b" style="display: inline-block; animation: mk-tick .32s">{{%(v)s}}</span></sc-if>'


def expand(html):
    def icon(m):
        attrs = dict(re.findall(r'(\w+)="([^"]*)"', m.group(1)))
        d = attrs.get("d") or ICONS[attrs["n"]]
        return SVG.format(s=attrs.get("s", "16"), w=attrs.get("w", "1.7"), d=d)

    html = re.sub(r'<seg x="([\w.]+)"\s*/>', lambda m: SEG % m.group(1), html)
    html = re.sub(r'<utabs x="([\w.]+)"\s*/>', lambda m: UTABS % m.group(1), html)
    html = re.sub(r'<tick v="([\w.]+)" e="([\w.]+)" o="([\w.]+)"\s*/>', lambda m: TICK % {'v': m.group(1), 'e': m.group(2), 'o': m.group(3)}, html)
    html = re.sub(r"<ic\s+([^>]*?)/>", icon, html)
    for name in sorted(MACROS, key=len, reverse=True):
        html = html.replace(name, MACROS[name])
    left = re.findall(r"\$[a-z][a-z0-9]+\b", re.sub(r"\{\{\s*\$index\s*\}\}", "", html))
    if left:
        raise SystemExit("unknown style macro: %s" % sorted(set(left))[:5])
    return html


def sections(text):
    out, name = {}, None
    for line in text.splitlines():
        if line.startswith("@@"):
            name = line[2:].strip()
            out[name] = []
        elif name:
            out[name].append(line)
    return {k: "\n".join(v).strip("\n") for k, v in out.items()}


def data_js(page_text=None):
    """The sample data for one page: data.js plus only the data/*.js modules the page uses (directly or through another module)."""
    base = (KIT / "data.js").read_text()
    mods = {p.stem: p.read_text() for p in sorted((KIT / "data").glob("*.js"))} if (KIT / "data").exists() else {}
    if page_text is None:
        keep = list(mods)
    else:
        defines = {m: set(re.findall(r"\bD\.(\w+(?:\.\w+)?)\s*=(?!=)", t)) for m, t in mods.items()}
        uses = lambda text: set(re.findall(r"\bD\.(\w+(?:\.\w+)?)", text))

        def hit(defs, want):
            heads = {w.split(".")[0] for w in want}
            return any(d in want or d in heads or d.split(".")[0] in want for d in defs)

        keep, want = [], uses(page_text) | uses(base)
        changed = True
        while changed:
            changed = False
            for m in mods:
                if m not in keep and hit(defines[m], want):
                    keep.append(m)
                    want |= uses(mods[m])
                    changed = True
        keep = [m for m in mods if m in keep]
    base = base.replace("/*%%MORE_DATA%%*/", "\n".join(mods[m] for m in keep))
    return re.sub(r"function makeData\(\) \{", "makeData() {", base, count=1)


def bare_page(s, meta, shell, stem):
    """A page with its own chrome (the workflow builder): no admin menu, the same overlays and runtime."""
    top = shell[: shell.index("</helmet>") + len("</helmet>")]
    overlays = shell[shell.index('<sc-if value="{{sh.dr.open}}"') : shell.rindex("</div>\n</x-dc>")]
    page = top + '\n<div style="position: relative">\n' + expand(s["main"]) + "\n" + overlays + "</div>\n</x-dc>\n"
    return page.replace("%%TITLE%%", meta.get("title", stem)).replace("%%STYLE%%", s.get("style", ""))


def page_parts(path):
    """The pieces of one page before they go into the shell: its sections, its meta, the expanded body and the title.
    The body is None for a page with its own chrome."""
    s = sections(path.read_text())
    meta = dict(line.split("=", 1) for line in s["meta"].splitlines() if "=" in line)
    if meta.get("shell") in ("builder", "bare"):
        return s, meta, None, None
    label, h1, sub = [x.strip() for x in s["head"].split("|")]
    label = re.sub(r"\[([^\]]+)\]\((\w+)\)", r'<a href="\2.dc.html" style="color: inherit; text-decoration: none">\1</a>', label)
    evals = ""
    if meta.get("eval"):
        evals = '<a class="mk-b2" href="Suite.dc.html" onClick="{{sh.evalGo}}" title="Opens the eval suite of this page" style="$btn2; height: 40px; border-color: {{evalBd}}; background: {{evalBg}}; color: {{evalFg}}"><ic n="beaker" s="14"/>Evals: {{evalText}}</a>'
    head = (
        '<div style="display: flex; flex-wrap: wrap; align-items: flex-start; justify-content: space-between; gap: 16px"><div style="min-width: 0; flex: 1 1 420px">'
        f'<div style="font-size: 11px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.1em; color: #4f4bcc">{label}</div>'
        f'<div style="margin-top: 6px; display: flex; flex-wrap: wrap; align-items: center; gap: 12px"><h1 style="margin: 0; font-family: Newsreader, serif; font-size: 32px; font-weight: 500; line-height: 1.1; letter-spacing: -0.01em; color: #17161a">{h1}</h1>{s.get("h1", "")}</div>'
        f'<p style="margin: 8px 0 0; max-width: 760px; font-size: 13.5px; font-weight: 500; color: #6f6d68">{sub}</p></div>'
        f'<div style="display: flex; flex-wrap: wrap; align-items: center; justify-content: flex-end; gap: 10px; flex: none; max-width: 100%">{evals}{s.get("actions", "")}</div></div>'
    )
    body = expand(head + "\n" + s["main"])
    title = meta.get("title", h1)
    return s, meta, body, re.sub(r"\{\{.*?\}\}", "", title).strip() or path.stem


def build_page(path, shell, runtime, data):
    s, meta, body, title = page_parts(path)
    data = data_js(path.read_text())
    if body is None:
        return finish(bare_page(s, meta, shell, path.stem), s, meta, runtime, data, path.stem), meta
    page = shell.replace("%%TITLE%%", title).replace("%%MINH%%", meta["height"]).replace("%%STYLE%%", s.get("style", "")).replace("%%MAIN%%", body)
    return finish(page, s, meta, runtime, data, path.stem), meta


def finish(page, s, meta, runtime, data, stem):
    rt = runtime.replace("STORE_KEY", "'mk-automation-3'").replace("DESIGN_H", meta["height"]).replace("PAGE_FILE", json.dumps(stem + ".dc.html")).replace("EVAL_SUITE", json.dumps({"Bots": "bots", "Agents": "coding", "Checks": "checks", "Hub": "hub", "Library": "tools", "Knowledge": "knowledge", "Workflows": "steps"}.get(stem, "steps"))).replace("PAGE_TAB", json.dumps(meta["tab"])).replace("MENU.forEach", json.dumps(MENU) + ".forEach")
    assert "MENU" not in rt
    js = (
        "class Component extends DCLogic {\n"
        f"  icons() {{ return this._ic || (this._ic = {json.dumps(ICONS)}); }}\n"
        f"  {data}\n"
        f"{rt}"
        "  page(st, H, D) {\n"
        f"{s.get('js', '    return {};')}\n"
        "  }\n}"
    )
    props = json.dumps({"$preview": {"width": 1440, "height": int(meta["height"])}})
    return page + f"<script type=\"text/x-dc\" data-dc-script data-props='{props}'>\n{js}\n</script>\n</body>\n</html>\n"


def main():
    args = sys.argv[1:]
    tag = args[args.index("--tag") + 1] if "--tag" in args else ""
    only = []
    if "--only" in args:
        for x in args[args.index("--only") + 1 :]:
            if x.startswith("--"):
                break
            only.append(x)
    OUT.mkdir(exist_ok=True)
    shell = expand_shell((KIT / "shell.html").read_text())
    runtime = (KIT / "runtime.js").read_text()
    data = data_js()
    metas = {}
    for path in sorted((KIT / "pages").glob("*.page")):
        out, meta = build_page(path, shell, runtime, data)
        metas[path.stem] = meta
        if not only or path.stem in only:
            (OUT / f"{path.stem}.dc.html").write_text(out)
            print("built", path.stem, len(out) // 1024, "KB")
    (KIT / "metas.json").write_text(json.dumps(metas, indent=1))
    preview(metas, tag)


def expand_shell(text):
    return text


def preview(metas, tag=""):
    pages = {}
    for f in sorted(OUT.glob("*.dc.html")):
        html = f.read_text()
        m = re.search(r'<script type="text/x-dc"[^>]*>([\s\S]*?)</script>', html)
        inner = html[html.index("<x-dc>") + 6 : m.start()]
        inner = re.sub(r"</x-dc>\s*$", "", inner.strip())
        h = re.search(r"<helmet>([\s\S]*?)</helmet>", inner)
        body = inner.replace(h.group(0), "") if h else inner
        t = re.search(r"<title>(.*?)</title>", html)
        mh = re.search(r"min-height: (\d+)px", body)
        pages[f.name.replace(".dc.html", "")] = {"head": h.group(1) if h else "", "body": body, "script": m.group(1), "title": t.group(1) if t else f.stem, "h": int(mh.group(1)) if mh else 1200}
    logo = pathlib.Path("/Users/shahryar/Documents/Programming/Elixir/mishka_cms/priv/static/images/mishka-logo.svg")
    import base64
    uri = "data:image/svg+xml;base64," + base64.b64encode(logo.read_bytes()).decode()
    blob = json.dumps(pages).replace("/_blob/ebb1f5ad7c40078191724173675fa4ae", uri).replace("</script>", "<\\/script>")
    mini = (KIT / "mini.js").read_text()
    (ROOT / "preview").mkdir(exist_ok=True)
    (ROOT / "preview" / ("app-%s.html" % tag if tag else "app.html")).write_text(
        '<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Automation preview</title><style>html,body{margin:0}</style></head><body><div id="mk-head"></div><div id="mk-root"></div>'
        f"<script>window.__PAGES__ = {blob};</script><script>{mini}</script></body></html>"
    )
    print("preview:", len(pages), "pages")


main()
