# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Events do
  @moduledoc """
  The CMS events a trigger may start on ("Which event" in the trigger form, #56, #144): every
  event the core and the installed extensions fire, read from the code, never a list kept here.

  ## Where the list comes from

    * `MishkaInstaller.Event.Discovery` finds every event a project fires in its compiled code:
      each `MishkaInstaller.Event.Hook.call/3` with a literal name (`"shop:order:paid"`), across
      every app that depends on the installer. Nothing has to be declared for it.
    * The names an Ash resource fires through the core's notifier
      (`MishkaCmsCore.Runtime.Resources.Notifiers.PluginHook`, `"<app>:<resource>:after_<action>"`
      and `"<app>:<resource>:after_save"`) are built at run time, so Discovery cannot read them;
      `MishkaAutomation.Hooks.ResourceEvents` gives them to it, with the resource, and the
      `"<app>:<resource>:before_<action>"` names of the core's
      `MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook`.
    * An extension may describe its events on `"automation:trigger_events"`: a label, the fields
      of its payload and the path of the record that names one event (its `id`). It is optional,
      and never needed for an event to start workflows.

  An extension declares an event by firing it:

      MishkaInstaller.Event.Hook.call("shop:order:paid", %{order: order, site_id: order.site_id})

  and, if it wants a label and a field list in the picker, by describing it:

      defmodule MyShop.AutomationEvents do
        use MishkaInstaller.Event.Hook, event: "automation:trigger_events", initial: %{priority: 50}

        @impl true
        def call(%{events: events} = data) do
          paid = %{
            key: "shop:order:paid",
            label: "Shop: an order is paid",
            fields: ["order.number", "order.total", "order.email"],
            id: [:order]
          }

          {:reply, %{data | events: events ++ [paid]}}
        end
      end

  It writes no listener: Automation taps every event an active trigger names
  (`MishkaAutomation.Triggers.Taps`), and a new extension needs no recompile of Automation.

  ## What is offered

  Every known event (`all/0`), except Automation's own (`automation:*`) and the installer's
  (`mishka_installer:*`), which are its plugin points, not things that happen on a site. Each
  entry has a `kind` read from its last part: `:before` (`before_publish`, `before`), `:after`
  (`after_create`) or `:info` (`published`, `paid`). A `:before` event asks "may this happen?" and
  is not offered to a trigger that runs in the background (#146). Nor is a name that does not
  read `app:thing:what` in lower case: a plugin point that collects parts (`agent:operations`) or
  one named after a module.

  `options/1` is the picker of one site: the core's events and those of every library always, an
  extension's only when the site has it (`MishkaCmsCore.Install.Extensions.installed?/2`), grouped
  by extension, then by resource, each choice reading "label · key" so a search finds either. An
  event's `label` is the one its extension described, else words read from its key
  (`cms_core:media_category:after_create` is "Media category: After create").

  ## The payload

  `heard/3` gives the run as its input the event's data made plain (`fields/1`): a record becomes
  its public attributes that are not sensitive, with its loaded public relationships, to a depth of
  three; a list of records a list of maps; a field that was not loaded is left out. Its `event_id`
  (`event_id/2`) is the record's id and its last change, so the trigger's dedupe drops the same
  event twice.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias Ash.Resource.Info
  alias MishkaCmsCore.Install.Extensions
  alias MishkaInstaller.Event.Discovery

  @event MishkaAutomation.Events.trigger_events()
  @engine %{private: %{ash_oban?: true}}
  @own ["automation", "mishka_installer"]
  @depth 3

  @typedoc "One event a trigger may start on."
  @type entry :: %{
          key: String.t(),
          label: String.t(),
          group: String.t(),
          kind: :before | :after | :info,
          apps: [atom()],
          resource: module() | nil,
          fields: [String.t()],
          id: [atom()] | nil
        }

  @doc "The event another extension describes its events on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  Every event a trigger may name, sorted by key: the ones Discovery found and the ones an
  extension described, Automation's and the installer's own left out (see the moduledoc).
  """
  @spec all() :: [entry()]
  def all do
    described = described()

    found =
      for %{event: key} = found <- Discovery.events(), offered_key?(key), into: %{} do
        {key, entry(key, found, described[key])}
      end

    extra =
      for {key, given} <- described,
          not is_map_key(found, key),
          into: %{},
          do: {key, entry(key, nil, given)}

    found
    |> Map.merge(extra)
    |> Map.values()
    |> Enum.sort_by(& &1.key)
  end

  @doc "The event `key`, found or described, with its label translated."
  @spec fetch(String.t()) :: {:ok, entry()} | :error
  def fetch(key) when is_binary(key) do
    with true <- offered_key?(key),
         given = Map.get(described(), key),
         found = found(key),
         true <- not is_nil(given) or not is_nil(found) do
      {:ok, entry(key, found, given)}
    else
      _unknown -> :error
    end
  end

  def fetch(_key), do: :error

  @doc "Whether some code fires `key`, or an extension described it."
  @spec known?(String.t()) :: boolean()
  def known?(key), do: match?({:ok, _entry}, fetch(key))

  @doc """
  The events a trigger running in the background may start on, for `site_id` (`nil`: every
  site's), as a picker's grouped options: `[{group, [{label, key}]}]`. A `:before` event is left
  out. `kept`, a key a trigger keeps that is no longer offered, stays among them under its key.
  """
  @spec options(String.t() | nil, String.t() | nil) :: [{String.t(), [{String.t(), String.t()}]}]
  def options(site_id, kept \\ nil) do
    extensions = MapSet.new(Extensions.installable(), & &1.app)

    offered =
      for entry <- all(),
          entry.kind != :before,
          event_shaped?(entry.key),
          on_site?(entry, site_id, extensions),
          do: entry

    offered
    |> Enum.group_by(& &1.group, &{"#{&1.label} · #{&1.key}", &1.key})
    |> Enum.sort_by(fn {group, _choices} -> group end)
    |> keep(kept, Enum.any?(offered, &(&1.key == kept)))
  end

  # A plugin point that collects parts ("agent:operations", "dashboard:widgets") or one named as a
  # module is not something that happened; an event reads "app:thing:what", in lower case.
  defp event_shaped?(key) do
    case String.split(key, ":") do
      [_app, _thing, _what | _rest] = parts -> "" not in parts and String.downcase(key) == key
      _short -> false
    end
  end

  defp keep(options, nil, _offered?), do: options
  defp keep(options, _kept, true), do: options
  defp keep(options, kept, false), do: options ++ [{gettext("No longer offered"), [{kept, kept}]}]

  @doc "The options of `options/2` with no groups, `{label, key}`, for a list that draws none."
  @spec flat_options(String.t() | nil, String.t() | nil) :: [{String.t(), String.t()}]
  def flat_options(site_id, kept \\ nil),
    do: site_id |> options(kept) |> Enum.flat_map(&elem(&1, 1))

  defp on_site?(_entry, nil, _extensions), do: true

  defp on_site?(%{apps: apps}, site_id, extensions) do
    case Enum.filter(apps, &MapSet.member?(extensions, &1)) do
      [] -> true
      installable -> Enum.any?(installable, &Extensions.installed?(site_id, &1))
    end
  end

  @doc """
  The fields of event `key`'s payload, as paths a condition or a step reads under `input.`: those
  its extension described, else the public attributes that are not sensitive of the resource an
  `after_*` event of the core's notifier hands over. `[]` when they are not known.
  """
  @spec field_paths(String.t()) :: [String.t()]
  def field_paths(key) do
    case fetch(key) do
      {:ok, %{fields: fields}} -> fields
      :error -> []
    end
  end

  defp described do
    added =
      case MishkaInstaller.Event.Hook.call(@event, %{events: []}) do
        %{events: events} when is_list(events) -> events
        _nothing -> []
      end

    added
    |> Enum.flat_map(&described/1)
    |> Map.new(&{&1.key, &1})
  end

  defp described(%{key: key, label: label} = given) when is_binary(key) and is_binary(label),
    do: [given]

  defp described(given) do
    Logger.warning("dropped a malformed trigger event #{inspect(given)}")
    []
  end

  defp found(key) do
    case Discovery.fetch(key) do
      {:ok, found} -> found
      :error -> nil
    end
  end

  defp entry(key, found, given) do
    parts = String.split(key, ":")
    resource = resource(found)
    kind = kind(List.last(parts))

    %{
      key: key,
      label: label(parts, given),
      group: group(parts),
      kind: kind,
      apps: (found && found.apps) || [],
      resource: resource,
      fields: fields_of(given, resource, kind),
      id: given && Map.get(given, :id)
    }
  end

  defp offered_key?(key), do: hd(String.split(key, ":")) not in @own

  defp resource(%{modules: modules}), do: Enum.find(modules, &Info.resource?/1)
  defp resource(nil), do: nil

  defp label(_parts, %{label: label}), do: Gettext.gettext(MishkaCmsCore.Gettext, label)
  defp label([_app, thing, what | _rest], nil), do: "#{humanise(thing)}: #{humanise(what)}"
  defp label([app, what], nil), do: "#{Extensions.humanise(app)}: #{humanise(what)}"
  defp label(_parts, nil), do: ""

  defp group([app, thing, _what | _rest]),
    do: "#{Extensions.humanise(app)} · #{humanise(thing)}"

  defp group([app | _rest]), do: Extensions.humanise(app)

  defp humanise(word), do: word |> String.replace("_", " ") |> String.capitalize()

  defp kind("before"), do: :before
  defp kind("before_" <> _action), do: :before
  defp kind("after_" <> _action), do: :after
  defp kind(_what), do: :info

  defp fields_of(%{fields: fields}, _resource, _kind) when is_list(fields),
    do: Enum.map(fields, &to_string/1)

  defp fields_of(_given, nil, _kind), do: []

  defp fields_of(_given, resource, :after),
    do: for(attribute <- visible(resource), do: to_string(attribute.name))

  defp fields_of(_given, _resource, _kind), do: []

  @doc """
  An event `key` happened with `record` (an Ash record or a plain map) and `meta` (the core's
  `%{site_id:, actor:}`): every trigger of the site that listens on it, and whose "Only when"
  holds, gets a `:hear` job with the event's id (`event_id/2`) and its plain data (`fields/1`),
  through the Trigger's `:signal` action (`MishkaAutomation.Resources.Actions.SignalTriggers`).
  The site is `meta`'s, else the record's `site_id`. Answers how many triggers were queued. An
  event a run caused (`meta.origin`, `MishkaAutomation.Engine.Origin`) hands its origin on, and
  the run it starts is one level deeper.

  `MishkaAutomation.Triggers.Taps` calls it, in a task of its own, only for a site that has a
  trigger on the event.
  """
  @spec heard(String.t(), struct() | map(), map() | nil) :: non_neg_integer()
  def heard(key, record, meta) do
    origin = MishkaAutomation.Engine.Origin.of_meta(meta)

    MishkaAutomation.signal_triggers!(
      key,
      %{
        type: "event",
        event_id: event_id(key, record),
        payload: fields(record),
        origin: origin,
        depth: origin && MishkaAutomation.Engine.Origin.next_depth(origin)
      },
      tenant: site_id(record, meta),
      context: @engine
    )
  end

  @doc "The site an event happened on: `meta`'s `site_id`, else the record's."
  @spec site_id(term(), map() | nil) :: String.t() | nil
  def site_id(record, meta) do
    case meta do
      %{site_id: site_id} when is_binary(site_id) -> site_id
      _none -> record_site(record)
    end
  end

  defp record_site(%{site_id: site_id}) when is_binary(site_id), do: site_id
  defp record_site(%{"site_id" => site_id}) when is_binary(site_id), do: site_id
  defp record_site(_record), do: nil

  @doc """
  The id of one event, which the trigger's dedupe compares: `"<key>:<id>:<changed at>"` with the
  record's id and its last change in microseconds. For a plain map it is the record the event's
  `id` path names (`[:order]`), else the first value of the map, by key, that has an `id`; `nil`
  when none has one.
  """
  @spec event_id(String.t(), term()) :: String.t() | nil
  def event_id(key, record) do
    path =
      case fetch(key) do
        {:ok, %{id: path}} when is_list(path) -> path
        _none -> nil
      end

    case named(record, path) do
      %{id: id} = named when not is_nil(id) -> "#{key}:#{id}:#{changed_at(named)}"
      _none -> nil
    end
  end

  defp named(record, nil), do: own_or_inner(record)
  defp named(record, path), do: get_in(record, Enum.map(path, &Access.key/1))

  defp own_or_inner(%{id: id} = record) when not is_nil(id), do: record

  defp own_or_inner(record) when is_map(record) do
    record
    |> plain_map()
    |> Enum.sort_by(fn {key, _value} -> to_string(key) end)
    |> Enum.find_value(fn
      {_key, %{id: id} = inner} when not is_nil(id) -> inner
      _other -> nil
    end)
  end

  defp own_or_inner(_record), do: nil

  defp plain_map(%_{} = record), do: Map.from_struct(record)
  defp plain_map(map), do: map

  defp changed_at(record) do
    case Map.get(record, :updated_at) || Map.get(record, :inserted_at) do
      %DateTime{} = at -> DateTime.to_unix(at, :microsecond)
      _none -> nil
    end
  end

  @doc """
  The data of an event as plain data a run takes as its input, with string keys: a record's public
  attributes that are not sensitive, with its loaded public relationships, to a depth of three; a
  list of records a list of maps; a field not loaded left out; any other struct `nil`.
  """
  @spec fields(struct() | map()) :: map()
  def fields(record) do
    case plain(record, @depth + 1) do
      %{} = plain -> plain
      _other -> %{}
    end
  end

  defp plain(%DateTime{} = at, _depth), do: DateTime.to_iso8601(at)
  defp plain(%NaiveDateTime{} = at, _depth), do: NaiveDateTime.to_iso8601(at)
  defp plain(%Date{} = at, _depth), do: Date.to_iso8601(at)
  defp plain(%Time{} = at, _depth), do: Time.to_iso8601(at)
  defp plain(%Decimal{} = number, _depth), do: Decimal.to_string(number)
  defp plain(%Ash.CiString{} = text, _depth), do: to_string(text)
  defp plain(%Ash.NotLoaded{}, _depth), do: :drop
  defp plain(%Ash.ForbiddenField{}, _depth), do: :drop
  defp plain(nested, 0) when is_map(nested), do: nil

  defp plain(%resource{} = record, depth) do
    case Info.resource?(resource) do
      true -> record_fields(resource, record, depth)
      false -> nil
    end
  end

  defp plain(map, depth) when is_map(map), do: plain_pairs(map, depth)

  defp plain(list, depth) when is_list(list) do
    for value <- list, (plain = plain(value, depth)) != :drop, do: plain
  end

  defp plain(atom, _depth) when is_atom(atom) and atom not in [nil, true, false],
    do: to_string(atom)

  defp plain(value, _depth), do: value

  defp record_fields(resource, record, depth) do
    names =
      Enum.map(visible(resource), & &1.name) ++
        Enum.map(Info.public_relationships(resource), & &1.name)

    names
    |> Enum.map(&{&1, Map.get(record, &1)})
    |> plain_pairs(depth)
  end

  defp plain_pairs(pairs, depth) do
    for {key, value} <- pairs,
        (plain = plain(value, depth - 1)) != :drop,
        into: %{},
        do: {to_string(key), plain}
  end

  defp visible(resource),
    do: resource |> Info.public_attributes() |> Enum.reject(& &1.sensitive?)
end
