# Handoff: the page assistant places pictures and components

2027-01-01. `docs/ai.md` ("In the page editor") and `docs/mcp-hub.md` ("What a page may hold") are the guides. #412,
its stages 1 to 3.

- **Done**: two reads of the hub, `media.find` and `components.find` (`Builder.PageParts`), which the page editor's
  assistant has beside the document's own two. A picture is named `media:<id>` and our code writes its address, sizes
  and alt text (`Builder.Pictures.fill/2`), for the assistant (`Builder.AskedDocument`) and for every other caller
  (`Hub.Call`). The prompt names the theme's colours (`Builder.PageLook`) and what this person may not do.
- **Decided**: `media.find` asks for the media library's own permission, so a person who may only edit pages gets no
  picture from the assistant. By hand that person can still pick one in the editor's library, which the core lets every
  admin read. To open it, widen `needs` of `media.find` in `Hooks.HubTools`.
- **Decided**: the assistant may not bring an address of its own. One that is in the page or in the person's last
  messages is taken. An outside agent may still write any address, as before.
- **Files for agents**: `docs/ai.md`, `docs/mcp-hub.md`, `CHANGELOG.md` updated. `GLOSSARY.md`, `TODO.md`,
  `FRICTION.md` and `usage-rules.md` not needed: no new word, and what is open is in the issue.
- **Migration**: `AssistantMessage` has two new columns, `pictures` and `no_picture`.
- **Checks**: `scenarios/assistant_page_parts_test.exs`, `builder/pictures_test.exs`, `builder/fitting_test.exs`,
  `hub/page_parts_test.exs`, `builder/assistant_page_tab_test.exs`.
- **Next**: a new component from the talk, and work beside the open page (#412, stages 4 and 5).
- **Questions for the owner**: none.
