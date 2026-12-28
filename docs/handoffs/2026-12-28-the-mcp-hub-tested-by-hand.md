# Handoff: the MCP hub's outside servers, tested by hand

2026-12-28.

- **Done**: [../mcp-hub-by-hand.md](../mcp-hub-by-hand.md) says how a person tests "Add a server" with nothing of their own:
  `scripts/outside_shop.py` plays a shop with an OpenAPI file, `scripts/outside_mcp.py` an MCP server. Both can be made
  slow, broken or changed with one `curl`.
- **When to use it**: a change to outside servers (`MishkaAutomation.Hub.Servers`, its kinds, their tools and cards), or a
  person who tests the hub page for the first time. Tests in code use `MishkaAutomation.Test.OutsideServer`.
- **Checks**: an agent that had not seen the page followed it in a browser, step by step, as a site's admin; its words are the
  screen's. Not tried: `gone` with a live workflow that uses the operation, and the stop after 5 failures.
- **Start and stop**: the two programs run only while somebody tests. The settings of step 1 belong to a developer's
  machine and are never committed to the CMS.
- **Guessed**: nothing.
- **Next**: the form's hint "Only https" stands there also where the developer setting allows `http://localhost`.
- **Files for agents**: `docs/INDEX.md`, `docs/mcp-hub.md` and `scripts/README.md` lead to the page. `CHANGELOG.md`,
  `GLOSSARY.md`, `FRICTION.md` and an ADR are not needed: nothing an admin sees changed.
- **Questions for the owner**: none.
