# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Events do
  @moduledoc """
  The CMS events a trigger may start on ("Which event" in the trigger form, #56). Each entry is
  one choice: a `key` (the event a trigger keeps), its `label`, and the installer events
  `MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook` fires for it (`heard`: an action and its
  master twin, which fire apart).

  The core's are a post published, a comment made, a document version published and a file
  uploaded; each of their installer events has one listener, `MishkaAutomation.Triggers.Listeners.*`,
  started with the extension, that hands the record to `MishkaAutomation.Triggers.heard/3`. Its
  cost when no trigger listens is one indexed read.

  Another extension adds a choice on `"automation:trigger_events"`, and calls
  `MishkaAutomation.Triggers.heard/3` from its own plugin on the event:

      defmodule MyShop.AutomationEvents do
        use MishkaInstaller.Event.Hook, event: "automation:trigger_events", initial: %{priority: 50}

        @impl true
        def call(%{events: events} = data),
          do: {:reply, %{data | events: events ++ [%{key: "shop:order:after_paid", label: "Shop: an order is paid"}]}}
      end

      defmodule MyShop.OrderPaid do
        use MishkaInstaller.Event.Hook, event: "shop:order:after_paid"

        @impl true
        def call(order, meta) do
          MishkaAutomation.Triggers.heard("shop:order:after_paid", order, meta)
          {:reply, order}
        end
      end
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  @event "automation:trigger_events"

  @core [
    %{
      key: "blog:blog_post:after_publish",
      label: gettext_noop("Blog: a post is published"),
      heard: ["blog:blog_post:after_publish", "blog:blog_post:after_master_publish"]
    },
    %{
      key: "blog:comment:after_create",
      label: gettext_noop("Blog: a comment is created"),
      heard: [
        "blog:comment:after_create",
        "blog:comment:after_create_public",
        "blog:comment:after_master_create"
      ]
    },
    %{
      key: "document:workspace_version:after_publish",
      label: gettext_noop("Documents: a version is published"),
      heard: ["document:workspace_version:after_publish"]
    },
    %{
      key: "cms_core:media:after_create",
      label: gettext_noop("Media: a file is uploaded"),
      heard: [
        "cms_core:media:after_create",
        "cms_core:media:after_master_create",
        "cms_core:media:after_form_upload",
        "cms_core:media:after_master_form_upload"
      ]
    }
  ]

  @typedoc "One event a trigger may start on."
  @type entry :: %{key: String.t(), label: String.t(), heard: [String.t()]}

  @doc "The event another extension adds a choice on."
  @spec event() :: String.t()
  def event, do: @event

  @doc "The core's choices, as the listeners hear them."
  @spec core() :: [entry()]
  def core, do: @core

  @doc "Every choice: the core's first, then each extension's, one per key, labels translated."
  @spec all() :: [entry()]
  def all do
    added =
      case MishkaInstaller.Event.Hook.call(@event, %{events: []}) do
        %{events: events} when is_list(events) -> events
        _nothing -> []
      end

    (@core ++ Enum.flat_map(added, &entry/1))
    |> Enum.uniq_by(& &1.key)
    |> Enum.map(&%{&1 | label: Gettext.gettext(MishkaCmsCore.Gettext, &1.label)})
  end

  defp entry(%{key: key, label: label} = entry) when is_binary(key) and is_binary(label),
    do: [%{key: key, label: label, heard: Map.get(entry, :heard, [key])}]

  defp entry(entry) do
    Logger.warning("dropped a malformed trigger event #{inspect(entry)}")
    []
  end

  @doc "The choice with `key`."
  @spec fetch(String.t()) :: {:ok, entry()} | :error
  def fetch(key) do
    case Enum.find(all(), &(&1.key == key)) do
      nil -> :error
      entry -> {:ok, entry}
    end
  end

  @doc "The choices as a select's options, `{label, key}`."
  @spec options() :: [{String.t(), String.t()}]
  def options, do: Enum.map(all(), &{&1.label, &1.key})
end

defmodule MishkaAutomation.Triggers.Listeners do
  @moduledoc """
  One mishka_installer plugin for each installer event of the core's CMS events
  (`MishkaAutomation.Triggers.Events.core/0`): each hands the record to
  `MishkaAutomation.Triggers.heard/3` under its choice's key and lets it go on unchanged. They are
  started by `MishkaAutomation.Application` (`all/0`).
  """

  @listeners (for %{key: key, heard: heard} <- MishkaAutomation.Triggers.Events.core(),
                  event <- heard do
                name =
                  event
                  |> String.replace(":", "_")
                  |> Macro.camelize()

                {Module.concat(__MODULE__, name), event, key}
              end)

  @doc "Every listener module."
  @spec all() :: [module()]
  def all, do: Enum.map(@listeners, &elem(&1, 0))

  for {module, event, key} <- @listeners do
    Module.create(
      module,
      quote do
        @moduledoc false
        use MishkaInstaller.Event.Hook, event: unquote(event), initial: %{priority: 90}

        @impl true
        def call(record, meta) do
          MishkaAutomation.Triggers.heard(unquote(key), record, meta)
          {:reply, record}
        end
      end,
      Macro.Env.location(__ENV__)
    )
  end
end
