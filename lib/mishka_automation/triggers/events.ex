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
  started with the extension, that hands the record to `heard/3`. Its cost when no trigger listens
  is one indexed read.

  Another extension adds a choice on `"automation:trigger_events"`, and calls
  `MishkaAutomation.Triggers.Events.heard/3` from its own plugin on the event:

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
          MishkaAutomation.Triggers.Events.heard("shop:order:after_paid", order, meta)
          {:reply, order}
        end
      end
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  @event MishkaAutomation.Events.trigger_events()
  @engine %{private: %{ash_oban?: true}}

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

  @doc """
  A CMS event (a `key` of a choice) happened to `record`: every trigger of the record's site that
  listens on it, and whose "Only when" holds, gets a `:hear` job with the event's id and the
  record's public fields (`fields/1`), through the Trigger's `:signal` action
  (`MishkaAutomation.Resources.Actions.SignalTriggers`). The cost when no trigger listens is one
  indexed read. Answers how many triggers were queued.
  """
  @spec heard(String.t(), struct() | map(), map() | nil) :: non_neg_integer()
  def heard(key, record, meta) do
    site_id = (is_map(meta) && meta[:site_id]) || Map.get(record, :site_id)

    MishkaAutomation.signal_triggers!(
      key,
      %{type: "event", event_id: record_id(key, record), payload: fields(record)},
      tenant: site_id,
      context: @engine
    )
  end

  defp record_id(key, %{id: id} = record) do
    at = Map.get(record, :updated_at) || Map.get(record, :inserted_at)
    "#{key}:#{id}:#{at && DateTime.to_unix(at, :microsecond)}"
  end

  defp record_id(_key, _record), do: nil

  @doc "The public fields of an event's record, as plain data a run takes as its input."
  @spec fields(struct() | map()) :: map()
  def fields(%resource{} = record) do
    case Ash.Resource.Info.resource?(resource) do
      true ->
        resource
        |> Ash.Resource.Info.public_attributes()
        |> Map.new(&{to_string(&1.name), plain(Map.get(record, &1.name))})

      false ->
        record |> Map.from_struct() |> plain()
    end
  end

  def fields(record) when is_map(record), do: plain(record)

  defp plain(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp plain(%NaiveDateTime{} = at), do: NaiveDateTime.to_iso8601(at)
  defp plain(%Date{} = at), do: Date.to_iso8601(at)
  defp plain(%Decimal{} = number), do: Decimal.to_string(number)
  defp plain(%Ash.CiString{} = text), do: to_string(text)
  defp plain(%_struct{}), do: nil

  defp plain(map) when is_map(map),
    do: Map.new(map, fn {key, value} -> {to_string(key), plain(value)} end)

  defp plain(list) when is_list(list), do: Enum.map(list, &plain/1)
  defp plain(atom) when is_atom(atom) and atom not in [nil, true, false], do: to_string(atom)
  defp plain(value), do: value
end
