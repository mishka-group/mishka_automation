# Provider page: fixes from the Chrome check (2026-12-21)

The Chrome check of #264 (the Provider page) found five bugs. Commits a83040cd and 9f182ab8 on
master fix them.

- **Typed key in the log.** The key window sent `key`. Phoenix only cuts the names the host lists
  (by default `["password"]`), so every keystroke and the save were logged with the key, and the
  dev live-reload frame showed it in the console. The `Auth` log filter (`key-log-filter.md`) cuts
  only keys that are already sealed. The six pages where a key or a secret is typed now set
  `@phoenix_live_opts Keyword.put(@phoenix_live_opts, :log, false)` after
  `use MishkaCmsCore.ExtensionLiveView`, because the core's `use` drops LiveView options. The six
  pages: Provider, Settings, One connection, Templates, MCP hub and One MCP server. Their
  components log nothing either. `secret_params_log_test.exs` runs with the host filter
  `["password"]` at debug level.
- **A refused key saved anyway.** `"automation:models:key_check"` (`AI.Hooks.KeyCheck`) makes one
  listing call before `ProviderKeys.save` seals anything:
  - Anthropic: `/v1/models` with `x-api-key`. Google: `/v1beta/models` with `x-goog-api-key`.
    Other wires: `/models` with a Bearer key.
  - 401 or 403 is refused. 404, 405 and 429 pass. Any other status, a timeout or a failed call
    is an error with a sentence.
  - A refusal or an error saves nothing. The page keeps every field except the key, and keeps the
    why when a key is replaced.
  - A typed address goes through `Auth.address` (SSRF) first, with a key or with none: "A model on
    your server" is asked unsigned, and an address replaced with no key typed is asked with the key
    it keeps (one read). One inside the network that the host does not allow is not saved, and the
    sentence says to add its host to `private_hosts` of `MishkaAutomation.AI.Auth`.
  - A provider whose test failed and that never passed one says "Did not pass its test", not
    "Connected" (`failed?` of `Settings.Providers`), on its page and in Settings.
  - With no plugin answering, the key is sealed unchecked.
- **Test it with no models** says "There is nothing to test yet…" and changes nothing.
- **Tile against By model.** `SpendPage.counted_models/3` (one count) returns `:every` when the
  provider is the only one of its kind. Its tiles then count every usage row of the kind, the same
  rows By model shows. With two providers of one kind, each counts its own model ids.
- **Board text.**
  - The address help is now drawn: gervaz draws `ui note` only for toggles, so a text field uses
    `ui description`.
  - A second key asks Name, Use it for, API key, in that order.
  - Turn it off uses the board's sentence. It keeps the backups sentence, which the board does
    not show.
  - An unused key says "never". A model call, an embed or a rerank notes its key in the memory
    runs' table (`Memory.Connections.noted/2`) and the Keeper writes one update a key a minute: no
    query in the call, and the time is at most a minute late. A refused key's health says so too.
  - A turned-off provider's Jobs card says "It is turned off" and has "Turn it on".
  - "More" stays: the board does not draw it, but #264 asks for it.

- **Long lists (2026-12-22).** A job's model and its fallback in Settings are a select up to 20
  models and a searched, paged list past that (`MishkaAutomationWeb.Settings.ModelPick`, radios of
  the form, its search box outside the form). The Knowledge forms' picks were searched already.
- **The four tiles are always drawn**, as on the board: a connected provider with no call says
  "$0.00 of … for all models". A provider connected on the open page, or in another tab, reads its
  numbers at once.

Tests: `secret_params_log_test.exs` (3), `ai/key_check_test.exs` (9), `provider_page_test.exs`
(23). 179 tests pass across the touched files and #265's.

Since #280 a crash of a key page leaves no typed key in the log (`MishkaAutomationWeb.SecretPage`).
Open: the pages keep their `@phoenix_live_opts` override until the core with mishka_cms_core#234,
which passes `log:` on in `ExtensionLiveView`, is released.
