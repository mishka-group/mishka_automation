# Handoff: the editor agents and MCP hub day, wrapped up (2026-12-14)

Read this first, then the day's task handoffs it points to. The branch of the Automation PR is
`feat/editor-agents-hub` (cut from local master, pushed with `-u`); the PR number is in the
wrap-up commit's PR (`gh pr list -R mishka-group/mishka_automation --state open`).

## Where things are

| Repo | Branch | State |
|---|---|---|
| `mishka_automation` (private) | `feat/editor-agents-hub` | PR to `master`; origin/master already held the day's earlier commits |
| `mishka_cms_core` | `feat/agent-actions` | pushed; the PR is the owner's, see the PR list in the wrap-up commit |
| `mishka_cms_builder` | `feat/editor-agents` | the owner opens the PR in parallel |
| `mishka_blog`, `mishka_document`, `mishka_cms_migration`, `mishka_cms` (host) | `feat/agent-actions` | the owner opens each PR in parallel |
| `guarded_struct` | `fix/ash-change-only-guarded` | one commit, the owner opens its PR |
| `mishka_file_seller` | `fix/subscription-pause-and-double` (worktree `_wt_fs_agents`) | PR #88, open |

The sibling PR numbers are not known here: see the PR list in the wrap-up commit. Check
`gh pr view <n> --json state` before pushing to any of them; the owner merges while you work.
The Automation checkout builds against the siblings as path dependencies (`mishka_dep`), so
`mix.lock` is the main checkout's own copy and is never staged.

## The day's arc, with the handoff that holds each part

1. **Hub UI rework**: built-in MCP card footers, plural counts, Add a rule asks Why, the rule
   picker, "Archived" with Restore and Delete permanently, the Clients card with eight rows.
   `2026-12-14-hubfix.md`, `-hubfix2.md`, `-hubfix3.md` (also the live security checks).
2. **Library pager and Used by**: the Tools and Workflows pagers show a window of pages on one
   line; a tool's default is one control with the rule's lock inside; Used by lists workflows and
   agents (`-hubfix3.md`, item 8; ADR 0030).
3. **The MCP hub guide** (`docs/artifacts/mcp-hub-guide`, slug `mcp-hub-guide`): an illustrated
   first-day guide, published privately to the owner as an artifact. The folder is the source;
   pictures are `.webp` under `images/`.
4. **Open to agents**: the hub section the builder adds on `"dashboard:page_parts"` and the one
   slim agents banner on every editor's Assistant tab (`-open-to-agents.md`, ADR 0031 amendment).
5. **The live MCP template demo**: an agent made a template and a draft page through MCP on the
   runtime's MCP live demo page (the core's template safety commits `c6c203b0`, `493ba0d5`,
   `694f0a30` came from it). No separate handoff exists: it was a live check, not a feature.
6. **The agent activity line**: the banner shows who is working now, through which MCP and on
   what, with a soft pulse; Recent folds out under it (`-readable-cards.md`, builder
   `PageAgents`).
7. **The Connect an agent dialog** in every editor, four steps, a key made in place, "Connected"
   live (`-connect-dialog.md`, #204).
8. **Readable cards with the 3 s fold**: a card reads as one sentence with the record's title,
   who asks by app and key, and links its editor; an answered card shows its answer and folds
   after about three seconds, then the next opens (`-readable-cards.md`; Automation
   `Hub.Asked`, `Hub.ClientApp`, `Hooks.BuilderAgentCards`).
9. **The Decisions answer flow**: the answered card turns green or rose in the list, fades out
   and the next opens under "Next waiting" (commits `d097c2b5`, `036a648f`).
10. **The "acts as" security fix** (`7852be11`): a hub card keeps the person its call acts as
    (`decision.acts_as`). Only that person, or someone reaching their site with at least their
    permissions, answers, gives or takes it back. A site admin never answers a master's card.
    Held by `Validations.MayAnswer`; ADR 0007 and 0021 amended; GLOSSARY "Acts as"; FRICTION
    rows. Tests: `hub_card_answer_test`, `builder_agent_dialog_test`, `decisions_page_test`.
11. **The locked cards**: a card the person may not answer is drawn with a lock and the sentence
    "Only a master can answer this one." and no Approve or Reject, on Decisions and in the editor
    (builder `183fc51`; the TODO line for it was dropped in `7374b5bd`).

## Open

- **Stage 14, host#114** (mishka-group/mishka_cms): the host proves every installed package
  declares its actions for agents. Open.
- **Stage 18, #205** (this repo): the MCP hub covers the whole CMS: coverage test, security
  review, Chrome pass and docs. Open.
- **TODO.md #193**: an MCP's and a key's rules are still an array on their row, not `HubRule`
  rows; their Rules tab has no Archived list yet.
- **TODO.md #204**: two lines under "Live everywhere": a Recent row opens the History sheet, not
  its entry, and a Recent row read from History names only the key, not the app or MCP.
- **The guide**: "Another site" chip has no picture (a gap note in its section 20, now also a
  TODO line); the pictures of the agent cards and the activity line were taken before the
  readable-cards polish and need a re-shoot.
- **Test data left in the dev DB** (disposable, never back it up): workflows named "Decide test
  ..." and "Guide test ...", and a draft "Draft · Dec 14, 2026, 09:44" on the MCP live demo page.
  The key `claude-code-builder-b41a` was revoked ("Live check finished"); the other
  `claude-code-builder-*` keys on Content were revoked earlier.
- Nothing in this repo is left uncommitted besides `mix.lock`.

## Gotchas

- **Two `setup` migrations**: the main checkout's gitignored `priv/repo/migrations` holds two
  migrations named `setup`, so `ash.setup` refuses there. In a worktree run
  `MIX_ENV=test mix ash.codegen setup` (FRICTION, 2026-12-14).
- **Host migrations**: after a resource change the host needs `mix ash.codegen <name>` and
  `mix ash.migrate` (`hub_client_app` for `mishka_automation_hub_clients.app`, see
  `-readable-cards.md`). The host does not reload Automation code: restart `cms-host-4030` after
  a cherry-pick before a live check.
- **The pre-commit hook compiles in dev** unless `MIX_ENV=test` is set: commit with
  `MIX_ENV=test git commit ...`, and use `MIX_ENV=test mix format` in a worktree.
- **Disk space**: the Mac had about 5 GB free at the end of the day. Remove finished worktrees
  and scratch clones before a fresh `_build`.
- **Release order**: core first, then the extensions (blog, document, migration, builder,
  file seller), then the host; every release bumps every dependent (mishka-release skill).
- A refusal needs a note (`AnswerShape`); the dialog's Reject stays disabled until words are typed.
- Local sign-in: a master at `http://localhost:4030/auth?master_user=true`; the test accounts
  are in the session scratchpad's `local-cms/CREDENTIALS.txt`, never copied into the repo.
