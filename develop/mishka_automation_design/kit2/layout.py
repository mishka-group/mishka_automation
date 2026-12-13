"""The canvas layout and the map board.

  python3 layout.py map      writes pages/Map.page from FAMILIES (run before build.py)
  python3 layout.py canvas   writes ../project2/canvas.json from the built pages (run after build.py)
"""
import json, pathlib, sys

KIT = pathlib.Path(__file__).resolve().parent
ROOT = KIT.parent
LAYOUT = [
    [["Map"], ["Main"], ["Workflows", "Workflow", "Editor"], ["Runs", "Run"], ["Templates"], ["Decisions"], ["Control"]],
    [["Bots", "Team", "Bot", "Channel", "Connect"], ["People", "Person"]],
    [["Library", "Tool", "Skill", "StepType"], ["Hub", "Server", "Client"], ["Knowledge", "Note"], ["Mcp"]],
    [["Trust"], ["Checks"], ["Evals", "Suite"], ["Agents", "Task", "Machine"]],
    [["Settings", "Connection", "Provider", "Plugin"], ["Mobile"], ["Patterns"]],
]
ORDER = [n for row in LAYOUT for fam in row for n in fam if n not in ("Control", "Mcp")] + ["Control", "Mcp"]  # added later: it keeps the numbers of the other boards
NUM = {n: i + 1 for i, n in enumerate(ORDER)}
NAMES = {"Main": "Overview", "Control": "Control room", "Editor": "Workflow builder", "Run": "One run", "Workflow": "One workflow", "Team": "One team", "Bot": "One bot", "Channel": "One social channel", "Connect": "Connect a platform", "Person": "One person",
         "Library": "Library", "Tool": "One tool", "Skill": "One skill", "StepType": "One step type", "Hub": "MCP hub", "Server": "One server", "Client": "One client", "Mcp": "One MCP", "Note": "One note", "Trust": "Trust and budgets",
         "Checks": "Checks and learning", "Suite": "One eval suite", "Agents": "Coding agents", "Task": "One coding job", "Machine": "One paired machine", "Connection": "One connection", "Provider": "One model provider", "Plugin": "One plugin",
         "Mobile": "On a phone", "Patterns": "Shared patterns"}
name = lambda f: NAMES.get(f, f)

# entry, what it is, [menu children: (file, [opens: (file, what you press)])], [opens from the entry: (file, what you press, [further: (file, press)])]
FAMILIES = [
    ("Main", "The live floor of every workflow", [("Control", [("Run", "an event or a span of a trace"), ("Workflow", "a box of the map")])], [("Workflow", "a lane, the failing banner", []), ("Workflows", "a group of squares, a level", []), ("Decisions", "a card that waits", []), ("Team", "a team on duty", []), ("Runs", "a number of the band", [])]),
    ("Workflows", "Every workflow, filter and bulk actions", [("Runs", [("Run", "a row")]), ("Templates", [("Workflow", "the draft it creates")])],
     [("Workflow", "a row or a card", [("Editor", "Edit in the builder"), ("Run", "one of its runs"), ("Suite", "its eval suite"), ("Person", "its owner"), ("Tool", "a tool it uses"), ("Connection", "the connection of a trigger")])]),
    ("Decisions", "Cards only people answer", [], [("Run", "Open the run", []), ("Workflow", "its level", []), ("Person", "who may answer", [])]),
    ("Bots", "Teams of bots and their channels", [], [("Team", "a team card", [("Bot", "a member"), ("Run", "a wake"), ("Channel", "a room")]), ("Channel", "a connected platform", []), ("Connect", "a platform that is not connected", [])]),
    ("Library", "Steps, tools and skills", [("Hub", [("Server", "a server"), ("Client", "a client"), ("Mcp", "an MCP")]), ("Knowledge", [("Note", "a note")])], [("StepType", "a step type", []), ("Tool", "a tool", [("Workflow", "a workflow that uses it")]), ("Skill", "a skill", [])]),
    ("Trust", "Levels, limits and spend", [("Checks", [("Run", "the run of a finding")]), ("Evals", [("Suite", "a suite")])], [("Workflow", "a request to go up", []), ("Workflows", "a level of the ladder", [])]),
    ("Agents", "Coding agents and where they run", [], [("Task", "a job", [("Run", "Open the run")]), ("Machine", "a machine", [])]),
    ("People", "Who made what and who answers", [], [("Person", "a person", [("Workflow", "what they made"), ("Bot", "their bot"), ("Machine", "their machine"), ("Decisions", "a card that waits")])]),
    ("Settings", "Models, connections, triggers, plugins", [], [("Provider", "a model provider", []), ("Connection", "a connection", [("Workflow", "a workflow that uses it")]), ("Plugin", "a plugin", []), ("Channel", "a chat channel", [])]),
]
ROAD = [("Templates", "Pick a ready workflow"), ("Editor", "Set its steps, tools and prompts"), ("Run", "Try it in the sandbox"), ("Workflow", "Publish it, it starts by itself"), ("Decisions", "A person answers its cards"), ("Trust", "It earns a higher level"), ("Evals", "Every change is tested first")]


def box(f, press="", small=False):
    n = NUM[f]
    pad = "5px 8px" if small else "7px 10px"
    size = "11.5px" if small else "12.5px"
    lab = f'<span style="display: block; font-size: 10.5px; font-weight: 600; color: #6f6d68">press {press}</span>' if press else ""
    return (f'<a class="mk-card" href="{f}.dc.html" style="display: flex; align-items: center; gap: 8px; border-radius: 10px; border: 1px solid #ecebe6; background: #ffffff; padding: {pad}; text-decoration: none; color: inherit">'
            f'<span style="flex: 1 1 auto; min-width: 0"><span style="display: block; font-size: {size}; font-weight: 700; color: #17161a">{name(f)}</span>{lab}</span>'
            f'<span style="flex: none; min-width: 20px; box-sizing: border-box; border-radius: 6px; padding: 1px 5px; background: #17161a; color: #ffffff; font-family: \'JetBrains Mono\', monospace; font-size: 10px; font-weight: 600; text-align: center">{n}</span></a>')


def branch(items):
    out = []
    for it in items:
        f, press = it[0], it[1]
        kids = it[2] if len(it) > 2 else []
        sub = ""
        if kids:
            sub = '<div style="margin: 5px 0 0 14px; padding-left: 10px; border-left: 2px solid #dcdaf7; display: flex; flex-direction: column; gap: 5px">' + "".join(box(k[0], k[1], True) for k in kids) + "</div>"
        out.append(f"<div>{box(f, press)}{sub}</div>")
    return "".join(out)


def write_map():
    cards = []
    for entry, what, menu, opens in FAMILIES:
        menu_html = ""
        if menu:
            rows = []
            for f, kids in menu:
                rows.append('<div><div style="display: flex; align-items: center; gap: 7px"><span style="width: 5px; height: 5px; flex: none; border-radius: 50%; background: #5b57d6"></span><div style="flex: 1 1 auto">' + box(f) + "</div></div>"
                            + ('<div style="margin: 5px 0 0 19px; padding-left: 10px; border-left: 2px solid #dcdaf7; display: flex; flex-direction: column; gap: 5px">' + "".join(box(k[0], k[1], True) for k in kids) + "</div>" if kids else "") + "</div>")
            menu_html = '<div style="margin-top: 12px"><div style="font-size: 10px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.1em; color: #4f4bcc">Under it in the menu</div><div style="margin-top: 6px; display: flex; flex-direction: column; gap: 7px">' + "".join(rows) + "</div></div>"
        cards.append(
            '<section style="$card; padding: 16px">'
            f'<a href="{entry}.dc.html" style="display: flex; align-items: center; gap: 10px; text-decoration: none; color: inherit"><span style="flex: 1 1 auto"><span style="display: block; font-family: \'Space Grotesk\', sans-serif; font-size: 16px; font-weight: 600; color: #17161a">{name(entry)}</span><span style="display: block; $sub; font-size: 11.5px">{what}</span></span>'
            f'<span style="flex: none; border-radius: 7px; padding: 2px 7px; background: #5b57d6; color: #ffffff; font-family: \'JetBrains Mono\', monospace; font-size: 11px; font-weight: 600">{NUM[entry]}</span></a>'
            + menu_html
            + '<div style="margin-top: 12px"><div style="font-size: 10px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.1em; color: #6f6d68">Opens from it</div><div style="margin-top: 6px; display: flex; flex-direction: column; gap: 6px">' + branch(opens) + "</div></div></section>")
    road = "".join(
        f'<a class="mk-card" href="{f}.dc.html" style="flex: 1 1 0; min-width: 0; display: block; border-radius: 12px; border: 1px solid #ecebe6; background: #ffffff; padding: 10px 12px; text-decoration: none; color: inherit"><span style="display: flex; align-items: center; gap: 7px"><span style="width: 20px; height: 20px; flex: none; border-radius: 50%; background: #5b57d6; color: #ffffff; font-size: 10.5px; font-weight: 800; display: flex; align-items: center; justify-content: center">{i + 1}</span><span style="font-size: 12.5px; font-weight: 700; color: #17161a">{name(f)}</span></span><span style="display: block; margin-top: 4px; $sub; font-size: 11.5px">{t}</span></a>'
        + ('<span style="flex: none; align-self: center; color: #a8a5a0"><ic n="chevr" s="14" w="2"/></span>' if i < len(ROAD) - 1 else "")
        for i, (f, t) in enumerate(ROAD))
    cols = [[], [], []]
    heights = [0, 0, 0]
    for card, fam in zip(cards, FAMILIES):
        size = 3 + len(fam[2]) * 2 + sum(len(k) for _, k in fam[2]) + sum(1 + len(o[2]) for o in fam[3])
        i = heights.index(min(heights))
        cols[i].append(card)
        heights[i] += size
    grid = "".join('<div style="display: flex; flex-direction: column; gap: 14px">' + "".join(c) + "</div>" for c in cols)
    page = f"""@@meta
title=Map: how the pages connect
height=1990
tab=overview
shell=bare
@@main
<div style="min-height: 1990px; box-sizing: border-box; padding: 40px 48px; background: #f6f5f2; font-family: Manrope, ui-sans-serif, system-ui, sans-serif; color: #1b1a18; font-size: 13px; line-height: 1.45; display: flex; flex-direction: column; gap: 18px">
<div style="display: flex; flex-wrap: wrap; align-items: flex-end; justify-content: space-between; gap: 16px"><div><div style="font-size: 11px; font-weight: 700; text-transform: uppercase; letter-spacing: 0.1em; color: #4f4bcc">Automation · the map</div><h1 style="margin: 6px 0 0; font-family: Newsreader, serif; font-size: 32px; font-weight: 500; line-height: 1.1; color: #17161a">How the pages connect</h1><p style="margin: 8px 0 0; max-width: 720px; font-size: 13.5px; font-weight: 500; color: #6f6d68">The sidebar entry Automation opens 9 entries. Three of them hold pages under them in the menu. Every other page is reached by pressing a thing on the page it belongs to, never from the menu. Press any box to open that page.</p></div>
<div style="display: flex; flex-wrap: wrap; align-items: center; gap: 12px; $sub"><span style="display: inline-flex; align-items: center; gap: 6px"><span style="border-radius: 6px; padding: 1px 6px; background: #5b57d6; color: #ffffff; font-family: 'JetBrains Mono', monospace; font-size: 10px">2</span>an entry of the menu</span><span style="display: inline-flex; align-items: center; gap: 6px"><span style="border-radius: 6px; padding: 1px 6px; background: #17161a; color: #ffffff; font-family: 'JetBrains Mono', monospace; font-size: 10px">4</span>the number of that board on the canvas</span></div></div>
<section style="$card; padding: 16px"><div style="font-family: 'Space Grotesk', sans-serif; font-size: 15px; font-weight: 600; color: #17161a">One job, from start to finish</div><div style="margin-top: 10px; display: flex; gap: 8px">{road}</div></section>
<div style="display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 14px; align-items: start">{grid}</div>
<div style="display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 14px">
<a class="mk-card" href="Mobile.dc.html" style="$card; display: flex; align-items: center; gap: 12px; padding: 14px 16px; text-decoration: none; color: inherit"><span style="width: 36px; height: 36px; $tile; background: #f2f1fc; color: #4f4bcc"><ic n="phone" s="17"/></span><span style="flex: 1 1 auto"><span style="display: block; font-family: 'Space Grotesk', sans-serif; font-size: 15px; font-weight: 600; color: #17161a">On a phone</span><span style="display: block; $sub">How the nested menu and the main pages behave on a small screen. The phone works.</span></span><span style="border-radius: 7px; padding: 2px 7px; background: #17161a; color: #ffffff; font-family: 'JetBrains Mono', monospace; font-size: 11px">{NUM['Mobile']}</span></a>
<a class="mk-card" href="Patterns.dc.html" style="$card; display: flex; align-items: center; gap: 12px; padding: 14px 16px; text-decoration: none; color: inherit"><span style="width: 36px; height: 36px; $tile; background: #eef1fb; color: #3d55b8"><ic n="layers" s="17"/></span><span style="flex: 1 1 auto"><span style="display: block; font-family: 'Space Grotesk', sans-serif; font-size: 15px; font-weight: 600; color: #17161a">Shared patterns</span><span style="display: block; $sub">Forms, drawers, confirms, toasts, the five states of a list, and what moves.</span></span><span style="border-radius: 7px; padding: 2px 7px; background: #17161a; color: #ffffff; font-family: 'JetBrains Mono', monospace; font-size: 11px">{NUM['Patterns']}</span></a>
</div>
</div>
@@js
    return {{}};
"""
    (KIT / "pages" / "Map.page").write_text(page)
    print("Map.page written,", len(ORDER), "boards")


def write_canvas():
    metas = json.loads((KIT / "metas.json").read_text())
    old = json.loads((ROOT / "project2" / "canvas.json").read_text())
    out = {k: old[k] for k in ("v", "createdOnFiles", "title", "launch", "pages", "notes", "designSystems") if k in old}
    out["boards"] = {}
    missing = [n for n in ORDER if n not in metas]
    y = 0
    for row in LAYOUT:
        x = row_h = 0
        for fam in row:
            for n in fam:
                if n not in metas:
                    continue
                h = int(metas[n]["height"])
                title = metas[n].get("title", n)
                out["boards"][f"{n}.dc.html"] = {"x": x, "y": y, "w": 1440, "h": h, "title": f"{NUM[n]} · {title}", "expand": "fill", "is_interactive": True}
                x += 1440 + 70
                row_h = max(row_h, h)
            x += 170
        y += row_h + 280
    # A board that was added later must not move the others: every board that was already placed keeps its x and y.
    for k, b in out["boards"].items():
        if k in old.get("boards", {}):
            b["x"], b["y"] = old["boards"][k]["x"], old["boards"][k]["y"]
    out["order"] = [f"{n}.dc.html" for n in ORDER if n in metas]
    out["notes"]["t1"]["y"] = -560
    out["notes"]["t1"]["maxW"] = 6000
    (ROOT / "project2" / "canvas.json").write_text(json.dumps(out, separators=(",", ":"), ensure_ascii=False) + "\n")
    print("canvas.json:", len(out["boards"]), "boards; not built yet:", missing)


if __name__ == "__main__":
    {"map": write_map, "canvas": write_canvas}[sys.argv[1]]()
