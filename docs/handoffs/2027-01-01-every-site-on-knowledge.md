# Handoff: Knowledge on All sites

2027-01-01, [#448](https://github.com/mishka-group/mishka_automation/issues/448), part B.

- **Done**: a master on All sites reads every site's Knowledge: memories, notes, sources, share requests, captures, what
  runs read, the numbers and Find by meaning. Each row says its site, and the Site filter (`?site=`) narrows the whole page.
- **Reads**: each resource has a `master_` twin of the page's read (`multitenancy :bypass_all` with
  `TenantContext, require_master: true`); of the primary read it is named `:every_site`, never `:master_read`, which an
  agent's tool would take to find the record it changes on any site. `Scope.reading/3` picks the one for who looks. The
  number of queries is the same for two sites and for five (`test/mishka_automation/knowledge/every_site_test.exs`).
- **Actions**: a row's button works on the site of the record it loads again, never on a site the browser sends. "New
  memory", "Capture" and "Add a note" take their site from the window's own field.
- **Search**: `Knowledge.Search.Everywhere`. One meaning arm for each embedder model, three at most, and `said` names the
  sites searched by words alone. It keeps no `KnowledgeSearch` row and runs no reranker. The memories of a plugin's store
  are found with their site picked.
- **Aggregates**: those of a memory, a note and a share request are `multitenancy :bypass`, as on `Connection`: the rows
  they count hang on a record of the same site.
- **Files for agents**: `CHANGELOG.md` and `docs/knowledge.md` updated. `GLOSSARY.md`, `docs/INDEX.md`, `TODO.md`, `usage-rules/`
  and `FRICTION.md` not needed.
- **Next**: Evals, then Settings and Channels on All sites.
- **Questions for the owner**: none.
