# 13. Script languages are a plugin kind, Lua the core's one

Issue #127 (2026-12-11), with Elixir (#128) as the second language.

## Why

Lua was written into every place that holds code: a Choose a path step's expression, a loop that
goes round while an expression is true, a group's Done when and a script step. A second language
(#128 Elixir, later #129 Python and #130 C++) would have meant a second branch in each of them, in
the Audit, in the save's permission check and in three builder forms.

## The decision

1. **A contract and a kind.** `MishkaAutomation.ScriptLanguage` is the contract (guarded_struct:
   `editor`, `isolation`, `permissions`, `on_by_default`, `longest`; `check/1`, and optional
   `expression/3`, `run/2`, `refused_calls/1`, `unknown_names/2`). `:script_languages` on
   `"automation:script_languages"` is the kind; `MishkaAutomation.ScriptLanguage.Lua` is the core's
   module. `MishkaAutomation.ScriptLanguages` is the one door: the Condition step, the join rule,
   the Audit and the save ask it, never a language directly.
2. **The language is kept next to the code.** `language` in a Choose a path step's settings, on a
   loop's pipe and in a Done when's `join_options`. None is Lua, and Lua is always stored as none,
   so every workflow written before this reads and saves exactly as it did.
3. **Off until a master turns it on, per site.** A language with `on_by_default` (Lua) is on
   everywhere. Any other is on for the sites a master lists in the global, master-only setting
   `automation.scripts.<key>.sites` (scope `:master`, declared by
   `MishkaAutomation.Hooks.AutomationSettings` for every such language). The core's settings have
   no "a master writes a value for one site that the site cannot change" scope, and Automation's
   Site limits form saves only for the actor's own site, so a list on the global row is the shape
   the core holds today. It is read from the settings cache: no query.
4. **Its own permission.** The language names both whole names, `admin:dashboard:automation:<part>`
   and its API twin (`permissions`, read by `ScriptLanguages.permissions/1`; since 2026-12-13 whole
   names, so the host's permission name check finds them in the code, as the core's agent
   operations list theirs); `MishkaAutomation.Provision` creates the pair of every
   language it sees. `ScriptWriter.refused/5` names the first language a save may not write:
   unknown, off for the site, or without its permission.
5. **Where it is enforced.** The save (`ScriptWriter`, the builder's `Document.check/3`) and the
   Audit (an error for a language off on the site, a note saying where the code runs). The
   Condition step checks again when it runs, so a language a master turns off stops a published
   workflow's conditions and loops too. A Done when gets no site when it runs (it runs under the
   group gate's row lock with the counts alone), so it is held by the save alone.
6. **A small choice in the forms.** "Written in" shows in Add a loop, the Pipe tab and the Group
   tab only when `ScriptLanguages.offered/3` holds more than one language for the person on the
   site (`Typed.languages?/1`), so a site with Lua alone sees nothing new. The words that named
   Lua in a choice ("A Lua expression", "Loop while Lua") now name an expression.
7. **Script steps stay Lua's.** `StepType.Script` runs its code through the Lua language's
   `run/2`. A script step in another language is that language's second stage (#128's restricted
   node), an owner decision.

## Consequences

- An extension adds a language with one module and one hook; nothing in Automation changes.
- A Done when written in a language that is later turned off keeps running until the workflow is
  saved again; the Audit shows it as an error at once.
- Tests: `test/mishka_automation/script_languages_test.exs` (a test language on the kind).

## Amendment, 2026-12-11

The list is no longer drawn on the CMS's settings page, where a master could only type site ids: a
master picks the sites by name on Automation's Settings page, Script languages (ADR 0019). The
setting, its key and the gate are unchanged.
