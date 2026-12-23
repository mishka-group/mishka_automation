# 12. CMS events are read from the code, and tapped while a trigger names them

Issue #144 (2026-12-11). The installer's event catalog (mishka-group/mishka_installer#130), its
taps (mishka-group/mishka_installer#131) and the core's declared resource events
(mishka-group/mishka_cms_core#182) are not built; the installer's `Event.Discovery` is.

## Why

The "A CMS event" trigger offered four events written in Automation, on every site, and only those
four had a listener, compiled with Automation. A shop's `order:paid`, a Document event or any new
extension's event could not start a workflow, and the core's own `<app>:<resource>:after_<action>`
names are built at run time, so no list read at compile time holds them. The issue's design waits
on the installer and the core; the owner asked for it to work with Automation's side alone and no
change in the core.

## The decision

1. **The picker is what the code fires.** `MishkaAutomation.Triggers.Events.all/0` reads
   `MishkaInstaller.Event.Discovery.events/0`. Automation's own plugin on
   `"mishka_installer:event:discovery"`, `MishkaAutomation.Hooks.ResourceEvents`, adds the names the
   core's `PluginHook` notifier and `PluginBeforeHook` change build for every resource of every
   loaded app's `:ash_domains`, with the resource, so their fields are its public attributes that
   are not sensitive. `"automation:trigger_events"` only labels and lists fields; it is never
   needed for an event to start a workflow.
2. **Per site, by the installed record.** An event of an app that is an installable extension is
   offered only where `Extensions.installed?/2` says so; the core's and the libraries' always. A
   `before_*` event and a name that does not read `app:thing:what` in lower case (a plugin point
   that collects parts, `agent:operations`) are not offered.
3. **A tap is a plugin module Automation makes at run time.** `MishkaAutomation.Triggers.Taps`
   creates one module per event (`Module.create/3`, its `config/0` written by hand so no
   `Mix.Project` is read, which works in a release) and registers and starts it with the installer,
   only for an event Discovery knows (no atom from a typed name). It is unregistered when the last
   active trigger on the event goes. Every node does the same from one broadcast; a node that sees
   the installer register a tap it has not made makes it and recompiles the event.
4. **The listened set lives in ETS on every node.** It is put from one read on change: the
   `ListenedEvents` notifier on `Trigger` and `Workflow` reads the site's `:listened` set and
   broadcasts it. At boot the AshOban `@reboot` action `:listen_all` reads every site's once; a node
   that starts later asks a peer. The tap checks the set, then the site switch, before anything
   else: a site with no trigger, Automation off or a paused workflow costs no read and queues no
   job. The run is queued from a supervised task (`max_children` bounded), never in the caller.
5. **The payload is plain.** A record becomes its public, non-sensitive attributes and loaded
   public relationships to a depth of three; the `event_id` is the record's id and its last change,
   or the first nested record's, so dedupe works for a plain-map event too.

## Consequences

- No event name is written in Automation; a new extension needs no recompile of Automation and no
  listener of its own.
- When the installer ships taps and the catalog, and the core declares its events, `Taps` becomes
  `Hook.tap/3` calls and `ResourceEvents` goes (`TODO.md`).
- "Answer the caller" (#146) is built for a webhook, the API and the hub (ADR 0048), not for an event.
- Tests: `test/mishka_automation/triggers/taps_test.exs` (with the test extension
  `test/support/probe_shop.ex`), `test/mishka_automation/triggers/fire_test.exs`.

## Amendment, 2026-12-11: a resource's "any way" choices

A workflow on "Media: After create" never started when someone uploaded a file: the upload runs
Media's `:master_form_upload` (a site admin's `:form_upload`), and the core's notifier fires one
event per action, so `cms_core:media:after_create` fires only for the plain `:create` no screen
runs. A person cannot know which action their screen uses. The core keeps "one event is one
action"; Automation covers it:

1. **Each resource with the notifier offers "any way" choices first**:
   `"<app>:<resource>:any_create"` ("Media: created (any way)"), `any_update` ("changed"),
   the core's own `after_save` ("created or changed") and `any_destroy` ("removed"), one per kind
   of action the resource has. Then each `after_<action>`, labelled "Media: after
   master_form_upload (one action)". An "any way" key is no event: `Triggers.Events.covers/1`
   gives the `after_<action>` events of its kind, read from the resource's actions
   (`Hooks.ResourceEvents.ways/1`); its fields are the resource's.
2. **Taps are on the covered events.** `Taps` keeps, for each tapped event and site, the trigger
   keys it reaches (`Taps.reaches/2`); a heard event runs one `:listening` read per key. A write
   runs one action and fires one `after_<action>` event, and `after_save` is never covered, so a
   trigger starts once per write. When Discovery scans again, the sites' sets are put again, so a
   key covers the actions the code has now.
3. The loop guard is unchanged: the origin goes with every key the event reaches.

Tests: `taps_test.exs` ("any way, or one action"), `loop_guard_test.exs` (an "any way" trigger's
own change through another action is skipped).
