# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TriggerType do
  @moduledoc """
  A kind of trigger: what may start a run of a workflow (#15, #56). The core's are by hand, on a
  schedule, a webhook, a CMS event and a signal (`MishkaAutomation.TriggerTypes`); another
  extension adds its own on `"automation:trigger_types"` (`MishkaAutomation.Plugins`), and the
  Triggers tab, its form and the Settings page draw it from this module alone.

      defmodule MyExtension.TriggerTypes.Inbox do
        @behaviour MishkaAutomation.TriggerType
        use Gettext, backend: MishkaCmsCore.Gettext

        def key, do: "my_extension.inbox"
        def label, do: gettext("A new email")
        def summary, do: gettext("An email reaches the inbox.")
        def settings, do: MyExtension.TriggerTypes.Inbox.Settings
        def icon, do: "chat"
        def started_by, do: :source
        def source, do: "inbox"
        def example, do: "support@site.test"
        def title(%{"address" => address}), do: gettext("Mail to %{address}", address: address)
        def code(%{"address" => address}, _context), do: address
      end

  Such a type fires a trigger of its own through `MishkaAutomation.Triggers.fire/2` (or the named
  signals of `MishkaAutomation.Triggers.signal/4`); a run it starts goes through
  `MishkaAutomation.start_run` with its `started_by/0`, so the checks before a start, the site
  switch and the "already running" rule hold for it as for the core's.

  `settings` is stored as a map with string keys after the settings module (a guarded_struct, or
  nil for none) has built it. A type that fires on a clock answers `next_at/2`.
  """

  @doc "Its key, unique among trigger types; an extension's starts with its name and a dot."
  @callback key() :: String.t()
  @doc "The kind's name, as a chip and a card show it (\"On a schedule\")."
  @callback label() :: String.t()
  @doc "One sentence on what starts it (\"Every hour, every night, or a cron line.\")."
  @callback summary() :: String.t()
  @doc "The guarded_struct module of its settings, or nil."
  @callback settings() :: module() | nil
  @doc "The name of its icon in `MishkaAutomationWeb.Design.Icons`."
  @callback icon() :: String.t()
  @doc "What a run it starts says started it (`MishkaAutomation.Run`'s `started_by_kind`)."
  @callback started_by() :: :person | :schedule | :event | :webhook | :chat | :signal | :source
  @doc "Where its signals come from, as the signal log shows it (`schedule`, `webhook`, `cms`)."
  @callback source() :: String.t()
  @doc "A short example the Settings page shows on the kind's tile."
  @callback example() :: String.t()
  @doc "The trigger's title from its settings (\"Every day at 02:00\")."
  @callback title(settings :: map()) :: String.t()

  @doc """
  What a trigger card shows in its box, for a person to copy: the cron line, the address, the
  event name. `context` holds
  `:trigger` (the row) and `:host` (the site's host).
  """
  @callback code(settings :: map(), context :: map()) :: String.t()

  @doc "When a trigger of this type fires next after `from`, in UTC; nil when it fires by itself."
  @callback next_at(settings :: map(), from :: DateTime.t()) :: DateTime.t() | nil

  @optional_callbacks next_at: 2
end
