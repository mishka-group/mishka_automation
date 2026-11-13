# Mishka Automation: the design as a local site

The 39 boards of the Automation design, as plain files you can run and click on your own machine.
It is the same markup, sample data and behaviour as the design canvas, without the canvas around it.

## Run it

```bash
cd site && python3 -m http.server 4388
```

Then open http://localhost:4388/ in a browser. It also works without a server: open `site/index.html`.

- The page opens on the Overview. The button **Boards** at the bottom left lists all 39 boards.
- A board has its own address: `http://localhost:4388/#Workflows`, `#Run`, `#Decisions`, `#Control`, `#Mobile`, `#Map` and so on.
- Everything can be pressed: rows open their page, forms open and save, tabs and filters work, numbers move by themselves.
- What you do (a new draft, an answered card, the chosen site) is kept for this browser tab only.
  "Reset the sample data" in the account menu at the top right starts again. A new tab starts fresh too.
- The fonts come from Google Fonts, so the look is exact only with a connection.

## What is in the folder

| Path | What it is |
|---|---|
| `site/index.html` | The page to open. It lists the boards and starts the runtime |
| `site/app.js` | The local runtime, about 10 KB: it draws a page from its markup and values, and moves between boards |
| `site/base.js` | What every board shares: the icons, the one sample world, forms, drawers, questions, toasts, the menu, the clock |
| `site/shell.js` | The admin chrome every board sits in |
| `site/pages/<Name>.js` | One file for each board: its markup and its own code |
| `kit2/pages/<Name>.page` | The source of a board, in parts: `@@meta`, `@@head`, `@@actions`, `@@main` (markup), `@@js` (code) |
| `kit2/shell.html`, `kit2/runtime.js` | The source of the chrome and of the shared behaviour |
| `kit2/data.js`, `kit2/data/*.js` | The sample world: workflows, runs, cards, people, bots, tools and the rest. Every number on a board is counted from it |
| `kit2/README.md` | How a board is written: the template rules and what a page can call |

The site is 2.8 MB in all, because the shared parts are written once and each board holds only its own part.

## Change something and build again

```bash
cd kit2 && python3 site.py
```

That writes `site/` again from the sources. `python3 build.py` writes the canvas files into `project2/` and one large preview file into `preview/`.

## Test it

```bash
cd kit2 && node test.mjs smoke --app ../site/index.html
```

It presses every control on every tab of every board (about 5,400) and reports any that does nothing or throws.
`node test.mjs static` checks the rules on the built canvas files (run `python3 build.py` first).
The tests need Google Chrome and `puppeteer-core`; its path is on line 5 of `kit2/test.mjs`.

## Where the truth is

The GitHub issues of `mishka-group/mishka_automation` are the source of truth for what to build: the plan (#2), one issue for each page, and the shared rules for navigation, live updates, shared patterns and the phone. This folder is the picture of those issues that you can click.
