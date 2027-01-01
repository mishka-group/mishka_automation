# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType do
  @moduledoc """
  A kind of trigger: what may start a run of a workflow (#15, #56). The core's are by hand, on a
  schedule, a webhook, a CMS event and a signal; another extension adds its own on
  `"automation:trigger_types"` (`MishkaAutomation.Plugins`), and the Triggers tab, its form and
  the Settings page draw it from this module alone.

      defmodule MyExtension.TriggerType.Inbox do
        use MishkaAutomation.TriggerType,
          key: "my_extension.inbox",
          label: "A new email",
          summary: "An email reaches the inbox.",
          settings: MyExtension.TriggerType.Inbox.Settings,
          icon: "chat",
          started_by: :source,
          source: "inbox",
          example: "support@site.test"

        use Gettext, backend: MishkaCmsCore.Gettext

        @impl true
        def title(%{"address" => address}), do: gettext("Mail to {$address}", address: address)

        @impl true
        def code(%{"address" => address}, _context), do: address
      end

  The values are checked when the type compiles, and its text is translated by `info/0`
  (`GuardedStruct.Contract`).

  Such a type fires a trigger of its own through `MishkaAutomation.fire_trigger/3` (or the named
  signals of `MishkaAutomation.signal/4`); a run it starts goes through
  `MishkaAutomation.start_run` with its `started_by`, so the checks before a start, the site
  switch and the parallel-runs limit hold for it as for the core's.

  `settings` is stored as a map with string keys after the settings module (a guarded_struct, or
  nil for none) has built it. A type that fires on a clock answers `next_at/2`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  guardedstruct do
    field :icon, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "The name of its icon in `MishkaAutomationWeb.Design.Icons`."

    field :started_by, atom(),
      enforce: true,
      derives: "validate(enum=Atom[person::schedule::event::webhook::chat::signal::source])",
      doc: "What a run it starts says started it (`MishkaAutomation.Run`'s `started_by_kind`)."

    field :source, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc:
        "Where its signals come from, as the signal log shows it (`schedule`, `webhook`, `cms`)."

    field :example, String.t(),
      enforce: true,
      derives: "validate(string, not_empty)",
      doc: "A short example the Settings page shows on the kind's tile."

    field :words, atom(),
      default: :passes,
      derives: "validate(enum=Atom[ours::outside::passes])",
      doc: """
      Whose words it hands the run (`MishkaAutomation.Guard.Words`, ADR 0100): `:outside` when nobody of the
      site wrote them, `:ours` when somebody did, `:passes` when only what starts it knows. One that says
      `:passes` and starts runs by a webhook, a chat or a source of its own counts as `:outside`.
      """

    callback :words_of,
             [settings :: map(), payload :: term()],
             :ours | :outside | :passes | {:outside, writer :: String.t() | nil},
             optional: true,
             doc: """
             Whose words this start hands the run, in place of `:words`, from the trigger's settings and what it
             heard; `{:outside, writer}` names who wrote them.
             """

    callback :title, [settings :: map()], String.t(),
      doc: ~s[The trigger's title from its settings ("Every day at 02:00").]

    callback :code, [settings :: map(), context :: map()], String.t(),
      doc: """
      What a trigger card shows in its box, for a person to copy: the cron line, the address, the
      event name. `context` holds `:trigger` (the row) and `:host` (the site's host).
      """

    callback :next_at, [settings :: map(), from :: DateTime.t()], DateTime.t() | nil,
      doc:
        "When a trigger of this type fires next after `from`, in UTC; nil when it fires by itself. `settings` name their `timezone`, the site's where they follow it (`MishkaAutomation.SiteClock.settled/2`).",
      optional: true

    callback :gives, [], [%{name: String.t(), doc: String.t()}],
      doc:
        "What it hands the run it starts, read as `{{input.<name>}}`: said to an agent that builds a workflow (`MishkaAutomation.Builder.StepSearch`).",
      optional: true

    callback :asked_by, [], String.t(),
      doc:
        "Other names people know it by, in English, which the builder's Library finds it by (\"cron, timer\" for a schedule).",
      optional: true
  end
end
