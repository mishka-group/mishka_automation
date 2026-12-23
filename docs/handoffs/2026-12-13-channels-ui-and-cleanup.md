# Handoff: real chat channels and plugins, hub and page UI fixes, neutral sample text (2026-12-13)

Everything is on local master (not pushed; the owner pushes). Sibling repos carry their part on
their own local branches: core and builder, blog, document `feat/automation-work`, gervaz
`fix/cache-bust-signed-urls`, file seller `feat/hub-tools`, host `feat/localize-routing`, chelekom
`chore/neutral-examples`.

## Done

- **Chat platforms and plugins come from mishka_installer.** New event `automation:channels`
  (`MishkaAutomation.Settings.Channels`, entry shape checked by `Channels.Channel`). Settings →
  Channels, the connections table, the channel count and the Connection page read it; with no plugin
  the part says "No channel plugin is installed." and names no platform. Settings → Plugins lists
  only Automation's own entries and installed packages; `Settings.Sample.channels/plugins/plugin/hooks`
  are deleted. Autonomy levels stays Automation's own entry (`Workflow.Trust.plugin/0`). New workflow
  and the Workflows "Starts from" filter offer only installed trigger types (`Triggers.Words.installed_kinds/0`).
- **Hub logic (#188 e2e).** Full-mode refusals point at tools/list, not find_tools; an MCP address
  takes `-` (`^[a-z][a-z0-9_]*(-[a-z0-9_]+)*$`), its name is 80 letters at most; one count everywhere
  (`Catalog.site_tools/1`, `Servers.site_tools/1`), server rows say "N turned off"; gervaz search
  select puts the picked label back on Escape.
- **UI.** Shared `Components.dark_block/1` keeps dark panels dark in the CMS dark theme (also the
  Level 4 card); Connect card is one fixed-height box; Workflows list fits a laptop with one filter
  row; Library, People, Settings, Decisions, Autonomy narrow-width fixes; phone tap targets 44px on
  the hub.
- **JSON placeholders** escape their braces for MF2 (Automation, Blog, Document, File seller; gervaz
  doc example), so translating them logs no warning.
- **Neutral sample text** in every repo: no Iranian names or places, `fa` replaced by `ar`/`he`/`ur`
  in tests, CI downloads `ar he` locales.

## Open

- Owner decisions: the Triggers page's "A chat message" stand-in tile (`Triggers.Words.kinds/0`);
  core's Vazirmatn share-card font and Turnstile's `fa`; chelekom maintainer credits.
- Library #189–#192: built. A channel of your own (#191) is tested for real, heard from and tried
  again when its service honours a key since 2026-12-23: `channel/trial.ex`, `channel/listening.ex`,
  `settings/channel_window.ex`, `StepType.repeat/2`. The shelves stay a LiveComponent until gervaz
  pages groups (`TODO.md`, Library).
- #188 stages 7 and 8, people-MCP "acts as" limits, per-tool calls today, two-tab realtime tests.
- Not done from the UI audit: Add a server tab error dots, first-click New MCP delay, Projects row
  lines (gervaz table), small Workflows items, the far-end scroll on pages other than the hub.
