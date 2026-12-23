# Handoff: People pages and the dead-end presses (2026-12-12)

Branch `lane/people` in the worktree `../mishka_automation_people`, made from local `master`; not pushed and not merged. The main session cherry-picks it.

## Done

- **Who holds all of Automation.** The first row on One person says which CMS permission gives it: `admin:dashboard:automation:*` ("Full access to Automation · …"), a CMS wildcard ("Full admin of the site in the CMS", with a link to the CMS's Users page), or a master (no Edit). Edit opens "Access of X in Automation": **Take all of Automation away** goes through the core's `User :remove_permission` as the reader, and **Undo** goes through `:add_permission` (`MishkaAutomation.People.CmsAccess`). Then Add a role opens. A reader without `admin:dashboard:permission` sees the button turned off, with the reason.
- **Give access** also gives `admin:dashboard:automation:workflow` when the reader may change permissions, and Undo takes it back. Otherwise the row reads "Has a role, cannot open Automation yet" and the person is not counted among people with access.
- **Masters keep their powers in a picked site.** This covers `Roster.owner?`, `MayAnswer.reads_all?`, the answer validation, `RaiseCeiling.raiser?`, and the ProjectMember and Removal action policies (`Resources.Checks.Master`).
- **Approvers.** A member counts only when their role holds `answer` and May answer is on. The form hides May answer for other roles and saves it as off. The deck shows a level card to a publisher whose "May raise up to" reaches its level. The roster agrees with the deck, sandbox cards included.
- **Counts.** Cards are computed in one pass over cards and people. The waiting tile says "on N people and every full admin". The person's waiting count comes from the deck read as them. "Made by them" uses the same filter as its list (no template tries), and the list foot reads "3 of 3 match · 214 people".
- **Live.** Reads run off the process and at most once every 2 s (`People.Helpers`). Since 2026-12-23 the People table is a gervaz table (`MishkaAutomation.PeopleRow`, #221): a change says whose row it moves (`People.Heard`), and only those rows are read and drawn again. On One person only the head and numbers are read again, and a panel reloads its first page only when its count moved. A CMS permission change reaches both pages through `Hooks.PeoplePermissions` on `cms_core:user:after_save`, which broadcasts `Topics.people/1`. Projects are followed too. An Undo that leaves the person with nothing goes back to People with a note.
- **One person's ⋯ menu** is `RecordPage.more`, as on One workflow. Add a role is hidden on a master's page and on the reader's own page. Give access is gated by `manage?`. Change the budget is hidden (TODO.md).
- **Settings › Who may use it.** The full admins' row counts the people holding all of Automation and links to the CMS's Users page. The role window says where raising and changing settings are given.
- **Delete.** A full admin or a master (also when acting in a site) deletes an archived workflow with runs at once, after typing its name (`MayDelete.skips_wait?/1`). Others keep the site's wait.
- **Pipeline:** a hook the installer stopped says who starts it again and links its plugin page. **One run:** "Restart from this step" with no current step says why.
- **Search** understands "full access", "full admin" and "master". A project filter keeps the full admins.

## Open

- `Trust.raiser?` / `Trust.may_raise` cover an acting master too (fixed after the merge).
- TODO.md: Change the budget (hidden), median answer time in SQL.
- Not checked in Chrome from this lane; check People, One person, Settings › Who may use it and the Danger zone on :4030 as a master (All sites and one site picked) and as a site admin after the cherry-pick.

## Gotchas

- The worktree's `deps` is a symlink to the main clone's, and `_build/test`, `mix.lock` and `priv/repo/migrations` were copied there. Never commit them. Run tests with `MIX_TEST_PARTITION=people MIX_ENV=test`.
- `MIX_ENV=test mix format`: a bare `mix format` compiles every dep for dev.
