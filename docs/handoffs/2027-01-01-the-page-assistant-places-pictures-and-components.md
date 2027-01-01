# Handoff: the page assistant places pictures and components

2027-01-01. `docs/ai.md` ("In the page editor") and `docs/mcp-hub.md` ("What a page may hold") are the guides. #412,
its stages 1 to 3.

- **Done**: two reads of the hub, `media.find` and `components.find` (`Builder.PageParts`), which the page editor's
  assistant has beside the document's own two. A picture is named `media:<id>` and our code writes its address, sizes
  and alt text (`Builder.Pictures.fill/2`), for the assistant (`Builder.AskedDocument`) and for every other caller
  (`Hub.Call`). The prompt names the theme's colours (`Builder.PageLook`) and what this person may not do.
- **Decided**: in the page editor `media.find` follows what the person may do by hand: who can pick from the Assets
  sheet gets the pictures. Over the hub it keeps the media library's own permission. "Never allowed" wins in both
  (`Builder.Pictures.by_hand?/2`).
- **Decided**: a call that asks a person makes a normal card, and the talk shows the same one with Yes and No
  (`AI.Assistant.Card`). The workflow builder's assistant asks nobody, as before.
- **Decided**: a picture's `sizes` follow its classes when the assistant changes them. A class a person changes by hand
  in the editor does not change `sizes`.
- **Decided**: the assistant may not bring an address of its own. One that is in the page or in the person's last
  messages is taken. An outside agent may still write any address, as before.
- **Files for agents**: `docs/ai.md`, `docs/mcp-hub.md`, `CHANGELOG.md` updated. `GLOSSARY.md`, `TODO.md`,
  `FRICTION.md` and `usage-rules.md` not needed: no new word, and what is open is in the issue.
- **Done since**: `page.details`, the title, the description and the share picture of the open page, into its draft.
  Then the layout and other pages, each in a draft of its own (`Builder.OtherDocument`, `pages.find`).
  Then a new component, after a yes (`Builder.NewComponent`, `components.add`).
- **Decided**: a component made here has no slot, since the core refuses `render_slot` in an agent's markup and that rule
  stays. It takes its content as attributes, and a person adds a slot in the component's editor.
- **Migration**: `AssistantMessage` has three new columns, `pictures`, `no_picture` and `drafts`.
- **Checks**: `scenarios/assistant_page_parts_test.exs`, `scenarios/assistant_card_test.exs`, `scenarios/assistant_page_details_test.exs`,
  `scenarios/assistant_other_document_test.exs`, `scenarios/assistant_new_component_test.exs`,
  `builder/pictures_test.exs`, `builder/picture_sizes_test.exs`, `builder/page_changed_test.exs`,
  `builder/fitting_test.exs`, `hub/page_parts_test.exs`, `builder/assistant_page_tab_test.exs`.
- **Eval cases** of the wishes are the suite "Page assistant" (`AI.Evals.PageEditor`). A new component is not among them:
  its card would wait in the Decisions of the site.
- **Next**: nothing of #412 but its stage 6, which stays with #402.
- **Questions for the owner**: none.
