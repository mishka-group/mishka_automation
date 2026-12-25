# Words a person reads

Hard rule 18 in detail. The backend is the core's, `MishkaCmsCore.Gettext`, as in every CMS
extension; this repo has no backend and no `priv/gettext` of its own. Current (2026-12-22).

- A module that shows text: `use Gettext, backend: MishkaCmsCore.Gettext`, then `gettext/1,2`
  and `dgettext/2` (a domain only when the core has it).
- How a message is written (MessageFormat 2, plural forms, isolates), in which language a task or a job speaks, and how a
  number, a date or a list is formatted: the skill `mishka-localize-image`, `references/languages.md`. Here a text that leaves
  the page is an agent's or the API's answer, a step's output, a card, a kept log line, a mail or a name; a sandbox starts with
  no language, as a task does; and a test compares through `unmarked/1`, `words/1` or `attribute_words/3`.
- A permission name is written whole (`~w(admin:dashboard:automation:run admin:api:automation:run)`),
  never glued from pieces; a prefix is `{:under, prefix}` (`test/mishka_automation/permission_names_test.exs`).
- Text declared at compile time (sidebar items, the installer's `extra`, a step type's label,
  settings): `gettext_noop/1`, translated where it is drawn.
- The domain and every resource with gervaz tables or forms:
  `use MishkaGervaz.Messages, backend: MishkaCmsCore.Gettext`.
- A refusal or an error a person reads is a translated sentence (`MishkaGervaz.Errors.translate_error/2`
  for Ash errors), never `inspect/1` or an exception's text.
- Never a literal string in a template, a flash or a notice.
- The core collects extensions' messages with `mix mishka_cms_core.gettext.extensions <paths>`
  into its public `.pot` files. Whether ours are taken in there is the owner's word, so do not pass its path to that task on your own; how
  its translations ship is the owner's decision (`FRICTION.md`).
