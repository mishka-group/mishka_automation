# Handoff: a fresh install makes its first workflow from the UI (track pj, 2026-12-02)

Branch `fix/first-project`, merged into `feat/stage-0-ground-work`.

## What a person sees now

- **New workflow's Site list** comes from the sites the person may use, not from projects: every
  active site for a master (`SiteState.get_active_sites/0`, the source the top bar's switcher
  reads), their own for anyone else. A site with no project is listed.
- **Create a project, inside New workflow.** On a site with no project the person sees, the Basics
  tab shows "Create a project" (filled in with "General") instead of the Project select. The
  project is made with the draft, in its transaction, with the person as first publisher. A person
  who may not make projects gets a notice saying whom to ask. The form is still gervaz's, so a
  plugin's fields still join it.
- **A default project per site.** `Workflow :create` with neither `project_id` nor `new_project`
  makes "General" (`Project.default_name/0`) while the site has no project; after that a project is
  required as before.
- **The empty Workflows page** shows "Create your first workflow" (opens New workflow), saying a
  General project is made with it while the site has none.

## Why a change on create, not a provision step

`MishkaAutomation.Resources.Changes.NewProject` on `Workflow :create`. Provisioning runs once per
install, with no actor: sites added later would get nothing, and the project would have no
publisher. The change covers every way a first workflow is made (form, template, API), in one
transaction, through `Project :create`'s own policies and `FirstPublisher`.

## Open

- **Projects page** (list, new, rename, people with role, delete when empty): built but not
  finished, on branch `wip/projects-page` (not merged). Its page test needs the route added to
  `test/support/router.ex`; then walk it. The design has no Projects board; #32 People gives roles.
- **Templates (Track F)** says "Make a project first"; once merged it can lean on `new_project` /
  the General default instead.
- A project made inside a workflow's transaction cannot take MishkaSlug's retry suffix: a new
  project named like an existing one fails with "taken". Ash also logs an `around_transaction`
  warning for that nested create.
- The table's own "No workflow matches" block still shows under the first-step band.
