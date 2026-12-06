# 9. Every template comes through automation:templates

Plan #106 (2026-12-06), stage #109.

## Why

Developer templates already arrived on the Mishka Installer event `automation:templates` as
modules, but the templates people saved from a workflow (`MishkaAutomation.SavedTemplate`) were
read beside the event by `MishkaAutomation.Template.list/1`. An operator could not switch them off
the way they switch off any other plugin, and no other extension could add a template that is data
rather than a module (an import, a marketplace).

## The decision

1. **The event state carries data as well as modules:**
   `%{modules:, entries:, context: %{site_id:, actor:}}`. `entries` are
   `MishkaAutomation.Template.Page.Entry` values a plugin adds for the site and the person in
   `context`; `context` also holds `key` when `Template.fetch/2` looks for one template.
2. **Saved templates are Automation's own installer plugin,** `MishkaAutomation.Hooks.SavedTemplates`,
   listed in `MishkaAutomation.Application.plugins/0`. It reads the site's usable saved templates in
   one read through the `:usable` action and appends them as entries. Stopping it in the installer
   hides them.
3. **`Template.list/1` and `Template.fetch/2` read modules and entries from the event's reply.**
   A `saved.<id>` is found only when the plugin's read, as that person, returns it.
4. **`Plugins.all/1` stays generic.** `Plugins.answer/2` hands a kind's event a fuller state and
   returns the whole reply; every other kind still passes `%{modules: core}`.

## Not chosen: one generated module per saved row

- Each row would add atoms that are never freed.
- Registering or starting each one recompiles the event's state module. The installer's docs say not
  to drive that from user input.
- Sites and policies would leave Ash: a compiled module cannot know who reads it.

## Consequences

- A saved template costs one read per listing, as before, and one read per `fetch/2` of a
  `saved.<id>`. Another kind of key reads nothing.
- A test that stops the plugin must switch it back on with `MishkaInstaller.Event.Event.enable/2`.
  `start` does not leave `:stopped`, and the stop is kept in Mnesia across runs.
