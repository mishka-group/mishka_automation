# Handoff: every agent key is made in the admin (#176, #182) (2026-12-13)

Branch `lane/noself` in the worktree `mishka_automation_noself`, on top of master `e995992e`. Not pushed; to be cherry-picked onto local master. File seller's side is one commit on its `feat/hub-tools` (#85).

## Done

- Owner decision: all access of all users lives only in the admin. Removed the visitor page `/account/agent-access`, Automation's kit (`priv/cms_ui_kits/mishka_automation.json`), the header link, `Hub.Account`, `HubClient :issue_own` with `HubOwnKey`, `Wait :own_hub_cards`, `AgentAccessLive`, `Test.AgentAccessPage`, the hub page's Agent access card and "Your own agent access" button, the Overview's Doctor, and the settings `automation.hub.site_user_keys` and `site_user_days`.
- `Provision` writes only the permission names again (no bundle, no pages); `Provision.allowed?/1` gates the Overview's "Not set up" badge, which stays.
- The consent page says the site's admins end a sign-in.

## Tests

`provision_test.exs`, `overview_setup_test.exs`, `hub/site_user_keys_test.exs` (was `own_keys_test.exs`), `hub/buyer_tools_test.exs` (an admin's key acting as the buyer reaches the buyer's tools through the key's door), plus the hub, settings and People suites: 436 passed.

## Open

- An Ask first card of a key acting as a site user asks that person (`Hub.Call`), who has no page to answer it now; it ends unanswered. Owner question: should such a card ask the site's admins too?
- An existing site keeps the old page, component and header link: remove them by hand (no backward compat).
