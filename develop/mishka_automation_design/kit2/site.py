"""Builds the design as a small local site: python3 site.py [out_dir]   (default ../site)

  index.html        the page to open; it lists the boards and starts the runtime
  app.js            the local runtime (a stand-in for the canvas runtime)
  base.js           what every page shares: the icons, the one sample world, the shared behaviour
  shell.js          the admin chrome with the shared form window, drawer, question and toasts
  pages/<Name>.js   one file for each board: its markup and its own code

Open index.html in a browser, or serve the folder:  python3 -m http.server 4321
The shared parts are written once, so the whole site is a few MB instead of one large file.
"""
import base64, json, pathlib, re, sys

KIT = pathlib.Path(__file__).resolve().parent
src = (KIT / "build.py").read_text()
B = {"__file__": str(KIT / "build.py"), "__name__": "kit_build"}
exec(compile(src[: src.rindex("\nmain()")], "build.py", "exec"), B)

OUT = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else KIT.parent / "site"
(OUT / "pages").mkdir(parents=True, exist_ok=True)
LOGO = pathlib.Path("/Users/shahryar/Documents/Programming/Elixir/mishka_cms/priv/static/images/mishka-logo.svg")
logo_uri = "data:image/svg+xml;base64," + base64.b64encode(LOGO.read_bytes()).decode()
EVAL = {"Bots": "bots", "Agents": "coding", "Checks": "checks", "Hub": "hub", "Library": "tools", "Knowledge": "knowledge", "Workflows": "steps"}


def js(value):
    """A value as a JavaScript literal that is safe inside a script file."""
    return json.dumps(value).replace("</script>", "<\\/script>").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")


def split(page):
    """The helmet part and the body part of a page, as the canvas runtime sees them."""
    inner = page[page.index("<x-dc>") + 6 :]
    inner = re.sub(r"</x-dc>\s*$", "", inner.strip())
    h = re.search(r"<helmet>([\s\S]*?)</helmet>", inner)
    return h.group(1), inner.replace(h.group(0), "")


shell = (KIT / "shell.html").read_text().replace("/_blob/ebb1f5ad7c40078191724173675fa4ae", logo_uri)
shell_head, shell_body = split(shell)
assert "%%STYLE%%" in shell_head and "%%MINH%%" in shell_body and "%%MAIN%%" in shell_body and "%%TITLE%%" not in shell_head + shell_body
(OUT / "shell.js").write_text("// The admin chrome every page sits in, with the shared form window, drawer, question and toasts.\nwindow.__SHELL__ = " + js({"head": shell_head, "body": shell_body}) + ";\n")

rt = (KIT / "runtime.js").read_text()
rt = (rt.replace("STORE_KEY", "'mk-automation-3'").replace("DESIGN_H", "self.META.h").replace("PAGE_FILE", "self.META.file")
      .replace("PAGE_TAB", "this.META.tab").replace("EVAL_SUITE", "this.META.suite").replace("MENU.forEach", json.dumps(B["MENU"]) + ".forEach"))
assert "MENU" not in rt
(OUT / "base.js").write_text(
    "// What every page shares: the icons, the one sample world (makeData) and the shared behaviour\n"
    "// (the clock, the store that all pages share, the menu, forms, drawers, questions, toasts).\n"
    "window.MkBase = class MkBase extends DCLogic {\n"
    f"  icons() {{ return this._ic || (this._ic = {json.dumps(B['ICONS'])}); }}\n"
    f"  {B['data_js'](None)}\n"
    f"{rt}"
    "};\n"
)

names = []; total = 0
canvas = json.loads((KIT.parent / "project2" / "canvas.json").read_text())
order = [n.replace(".dc.html", "") for n in canvas["order"]]
for path in sorted((KIT / "pages").glob("*.page")):
    s, meta, body, title = B["page_parts"](path)
    stem = path.stem
    code = ("class Component extends MkBase {\n"
            f"  get META() {{ return {json.dumps({'file': stem + '.dc.html', 'tab': meta['tab'], 'suite': EVAL.get(stem, 'steps'), 'h': int(meta['height'])})}; }}\n"
            "  page(st, H, D) {\n" + s.get("js", "    return {};") + "\n  }\n}")
    if body is None:
        head, whole = split(B["bare_page"](s, meta, shell, stem))
        rec = {"title": meta.get("title", stem), "h": int(meta["height"]), "head": head, "body": whole, "js": code}
    else:
        rec = {"title": title, "h": int(meta["height"]), "style": s.get("style", ""), "main": body, "js": code}
    text = f"// Board: {rec['title']}\nwindow.__page({json.dumps(stem)}, {js(rec)});\n"
    (OUT / "pages" / f"{stem}.js").write_text(text); total += len(text); names.append(stem)

names = [n for n in order if n in names] + [n for n in names if n not in order]
titles = {n: canvas["boards"][n + ".dc.html"]["title"] for n in names if n + ".dc.html" in canvas["boards"]}
(OUT / "app.js").write_text((KIT / "local.js").read_text())
(OUT / "index.html").write_text(
    '<!doctype html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n<meta name="viewport" content="width=device-width, initial-scale=1">\n'
    "<title>Mishka Automation: design preview</title>\n<style>html,body{margin:0}"
    "#mk-boards{position:fixed;left:12px;bottom:12px;z-index:9999;font:600 12px/1.3 system-ui,sans-serif}"
    "#mk-boards summary{list-style:none;cursor:pointer;border-radius:20px;padding:7px 12px;background:#17161a;color:#fff;box-shadow:0 6px 18px rgba(23,22,26,.25)}"
    "#mk-boards summary::-webkit-details-marker{display:none}"
    "#mk-boards nav{position:absolute;left:0;bottom:38px;width:340px;max-height:70vh;overflow:auto;border-radius:12px;border:1px solid #ecebe6;background:#fff;padding:6px;box-shadow:0 14px 34px rgba(23,22,26,.2)}"
    "#mk-boards a{display:block;border-radius:8px;padding:6px 9px;color:#17161a;text-decoration:none;font-weight:600}#mk-boards a:hover{background:#f2f1fc;color:#4f4bcc}</style>\n</head>\n<body>\n"
    '<div id="mk-head"></div>\n<div id="mk-root"></div>\n'
    '<details id="mk-boards"><summary>Boards</summary><nav>'
    + "".join(f'<a href="#{n}">{titles.get(n, n)}</a>' for n in names)
    + "</nav></details>\n"
    f"<script>window.__NAMES__ = {json.dumps(names)};</script>\n"
    '<script src="app.js"></script>\n<script src="base.js"></script>\n<script src="shell.js"></script>\n'
    "<script>document.getElementById('mk-boards').addEventListener('click', function (e) { if (e.target.tagName === 'A') { this.removeAttribute('open'); } }); window.__mk.start();</script>\n</body>\n</html>\n"
)
size = sum(f.stat().st_size for f in OUT.rglob("*") if f.is_file())
print("site:", len(names), "boards,", round(size / 1e6, 1), "MB in", OUT)
