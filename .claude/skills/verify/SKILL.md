---
name: verify
description: Run Mishka Automation inside the CMS from a fresh clone and use a change as a person would. Use before calling a change done when anyone can see or feel it - a page, a form, a run, a card, a permission, a word - or when asked to check, try or show it in the browser.
---

# Verify a change like a user

The suite proves the code; this proves the feature. Everything here is test data on your own machine:
your own clone, port and database. The owner's `:4040`, the shared `:4030` and the database
`mishka_cms_dev` are not yours to start, stop, reset or seed.

## 1. Start

Needs Elixir and Erlang from `.tool-versions`, PostgreSQL 18 with pgvector on localhost (user
`postgres`), and [bun](https://bun.sh). Put the two clones side by side in a new folder: Automation has no
server of its own, it runs in the CMS.

```bash
git clone https://github.com/mishka-group/mishka_cms
git clone -b <your branch> https://github.com/mishka-group/mishka_automation
cd mishka_cms
export PORT=4057 DB_NAME=mishka_automation_verify
mkdir -p __extensions && ln -s ../../mishka_automation __extensions/mishka_automation
perl -0pi -e 's/(  ash_domains: \[\n)/$1    MishkaAutomation,\n/; s/(  extensions: \[\n)/$1    MishkaAutomationWeb,\n/' config/config.exs
perl -0pi -e 's/(  defp deps do\n    \[\n)/$1      {:mishka_automation, path: "__extensions\/mishka_automation"},\n/' mix.exs
mix deps.get
```

These edits, the lock and the migrations below are local to this clone: never commit them.
A Mishka package you changed as well is cloned beside the two and linked in `__extensions/` the same way.

## 2. Sample data

```bash
mix assets.setup && mix assets.build
mix ecto.create && mix oban.install --yes
mix ash.codegen verify && mix ash.migrate
mix copy_js_assets
mix run priv/repo/dev_seeds.exs
mix phx.server        # its own terminal or in the background, the output in a file you can read
```

Use these steps and not `mix dev_reset`: that one also drops the CMS's test database, which another
clone may be using. The server is ready when `curl -s -o /dev/null -w '%{http_code}'
http://localhost:4057/_health` says 200; until then it compiles the sites.

After a change to Automation's code, restart the server: the reloader does not see `__extensions/`.
After a change to a resource, `mix ash.codegen <what_changed> && mix ash.migrate` first.

## 3. Sign in

The seeds make three sites, each with the same roles at `<role>@<site>.test`. The sample workflows are only
on the site `localhost`; `site-a` and `site-b` are the empty ones, good for a list with nothing in it.

| Who | Where | Email |
|---|---|---|
| master, every site | `http://localhost:4057/auth?master_user=true` | `master@example.com` |
| `localhost`'s admin | `http://127.0.0.1:4057/auth` | `admin@localhost.test` |
| runs Support's workflows, may not edit them | `http://127.0.0.1:4057/auth` | `sara.nilsson@localhost.test` |
| reads Automation, a member of no project | `http://127.0.0.1:4057/auth` | `automation_viewer@localhost.test` |
| an empty site's admin | `http://site-a.localhost:4057/auth` | `admin@site-a.test` |

Their one password is the default in `user/2` of `mishka_cms_core/lib/mishka_cms_core/dev/generator.ex`
(in `deps/`). Read it there; never write it in a file, a message or a screenshot. Sign in once a role: a
refused try counts against you, and the limiter then locks the address (restarting the server clears it).
Each host name keeps its own sign-in, so the master on `localhost` and a person on `127.0.0.1` stay signed
in side by side; sign one person out (the menu at the top right) before the next.

## 4. Use it

1. Open the page you changed as the master, on one site and on All sites, then as the site's admin.
2. Do the thing the change is for, to its end. For the engine, at least one real run: Automation ›
   Workflows (`/admin/dashboard/automation/workflows`), open a sample such as "Close solved tickets",
   **Run now**, give the input it asks for, **Start the run**, and follow the run
   until it ends or waits for a person; answer its card under Decisions.
3. Then what a person does wrong: an empty or bad value, a reload in the middle, the page open in two
   tabs, a phone's width (375), a list with nothing in it.
4. Compare the page with its board in `develop/mishka_automation_design/site/`.

## 5. Something must be refused

A permission that was never seen refusing is not checked. As Sara, open "Close solved tickets" (Support): there
is **Run now** but no **Edit in the builder**, and its `/edit` address opened by hand sends you back with "You can
see this workflow but not change it." As the viewer the list is empty and the same address says "This workflow is
not one you may open here." When your change has a rule of its own, also try the one person who may not.

## 6. Show

Done means you can show all of this, from this run:

- what you did and saw, one line a step, for each role, with the address;
- a screenshot of the changed page, one at phone width (no password, key or real person in it);
- what was refused, and the sentence the person read;
- the server's log and the browser's console over that time: every error and warning, or "none".

Anything you could not run is named with its reason, never left out. A step here that was wrong or
flaky is fixed in this file in the same commit.

Afterwards stop your server, then `mix ecto.drop` with the same `DB_NAME`.
