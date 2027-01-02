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
  is offered only when a workflow can answer it ("An event that waits for an answer"). Nor is a name that does not
  read `app:thing:what` in lower case: a plugin point that collects parts (`agent:operations`) or
  one named after a module. Nor is an event another one stands for: a described event names those in
  its `instead_of`, so a person does not choose between two that read the same. A trigger that
  already listens on one goes on.

  An extension's own event for something its resource's actions do too, told however it came about, says
  `among: "blog:blog_post"`: it stands in that resource's group and before the events of single actions.

  `options/1` is the picker of one site: the core's events and those of every library always, an
  extension's only when the site has it (`MishkaCmsCore.Install.Extensions.installed?/2`), grouped
  by extension, then by resource, each choice reading "label · key" so a search finds either. An
  event's `label` is the one its extension described, else words read from its key
  (`blog:post:published` is "Post: Published").

  ## Any way, or one action

  The core's notifier fires one event per action (`after_create`, `after_master_form_upload`), and
  a person cannot know which action their screen runs: Media's upload form runs
  `:master_form_upload` for a master and `:form_upload` for a site admin, never `:create`. So each
  resource with the notifier also offers an "any way" choice per kind of action it has, before its
  per-action ones:

    * `"<app>:<resource>:any_create"`, "Media: created (any way)": every create action;
    * `"<app>:<resource>:any_update"`, "Media: changed (any way)": every update action;
    * `"<app>:<resource>:after_save"`, "Media: created or changed (any way)", the core's own;
    * `"<app>:<resource>:any_destroy"`, "Media: removed (any way)": every destroy action;
    * then each `after_<action>`, "Media: after form_upload (one action)".

  An action and the one a master runs in its place (`:publish` and `:master_publish`,
  `MishkaAutomation.Hooks.ResourceEvents.twins/1`) are one choice, `after_publish`, as a person sees
  one button: whichever of the two events a trigger names, it `covers/1` both, so it starts whoever
  pressed it. A trigger that names the master's keeps its key and reads as the one choice.

  An "any way" key is no event: it `covers/1` the `after_<action>` events of its kind, read from
  the resource's actions, and `MishkaAutomation.Triggers.Taps` taps each of them for it. A write
  runs one action, which fires one of them, so it starts one run. Its fields are the resource's,
  as for one action.

  ## An event that waits for an answer

  The code that fires some events reads what comes back, so a workflow can answer them inside the
  action that asks (`MishkaAutomation.Triggers.Answer`, #146). An entry's `answer` says how the
  answer goes back into the event's data (`MishkaAutomation.Triggers.Answer.Shape`):

    * `:changeset`: the data is an `Ash.Changeset`; the answer lets it pass or refuses it with a
      sentence. Every `before_<action>` event of the core's
      `MishkaCmsCore.Runtime.Resources.Changes.PluginBeforeHook` is one, an action and its master's
      (`:create` and `:master_create`) one choice;
    * `{:key, name}`: the data is a map; the answer's value `name` is put under its key `name`;
    * `{module, function}`: the extension puts it in itself.

  An extension describes one of its own events as answering beside its label:

      %{key: "shop:price:asked", label: "Shop: a price is asked",
        fields: ["product_id", "price"], answer: {:key, :price},
        after: "shop:price:shown", once: "Start once a price is shown instead"}

  Such a workflow answers at once and cannot ask a person, so in the picker it says so and stands
  after every event that is told once the thing is done. Its `after` names the one that tells the
  same thing once it is done, and `once` is the button that starts there instead (`told_after/1`).
  The core's `before_<action>` needs neither: its resource names its `after_<action>`.

  An event with none (`nil`), every `after_*` one among them, has nobody who reads an answer, so it
  only ever starts a run in the background.

  ## Whose words it hands over

  A description may say it: `words: :outside` for what a visitor wrote, `words: :ours` for what staff did.
  Without it the event's actor and its resource tell (`touched/3`), and one that hands over no record and names
  nobody counts as from outside. A run that starts on words from outside handles them with more care
  (`MishkaAutomation.Guard.Words`). What the CMS itself fires is described by where its name begins (`words/1`).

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
  alias MishkaAutomation.Engine.Origin
  alias MishkaAutomation.Guard.{Limits, Words}
  alias MishkaAutomation.Hooks.ResourceEvents
  alias MishkaAutomation.Hub.Caller
  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.People
  alias MishkaCmsCore.Install.Extensions
  alias MishkaInstaller.Event.Discovery

  @event MishkaAutomation.Events.trigger_events()

  # The events the CMS fires with no record of a resource: a request holds what its visitor sent, and a file, a note
  # or a comment of a review may come from anybody.
  @cms [
    {"web:", :outside},
    {"api:", :outside},
    {"auth:", :outside},
    {"mail:", :outside},
    {"notify:", :outside},
    {"runtime:page:", :outside},
    {"runtime:render:", :outside},
    {"runtime:tenant:", :outside},
    {"runtime:", :ours},
    {"seo:", :ours},
    {"settings:", :ours},
    {"account:", :outside},
    {"builder:review:", :outside},
    {"builder:", :ours},
    {"cms_core:media:after_purge", :outside},
    {"cms_core:media:after_replace", :outside},
    {"cms_core:user:master_creation_refused", :outside},
    {"failure:", :ours},
    {"installer:", :ours},
    {"knowledge:", :outside},
    {"sidebar:", :ours},
    {"topbar:", :ours}
  ]
  @engine %{private: %{ash_oban?: true}}
  @own ["automation", "mishka_installer"]
  @depth 3
  @any_way %{"any_create" => :create, "any_update" => :update, "any_destroy" => :destroy}
  @rank %{"any_create" => 0, "any_update" => 1, "after_save" => 2, "any_destroy" => 3}

  @typedoc "One event a trigger may start on."
  @type entry :: %{
          key: String.t(),
          label: String.t(),
          group: String.t(),
          among?: boolean(),
          kind: :before | :after | :info,
          apps: [atom()],
          resource: module() | nil,
          fields: [String.t()],
          id: [atom()] | nil,
          covers: [String.t()],
          instead_of: [String.t()],
          answer: answer() | nil
        }

  @typedoc "How the answer of a workflow goes back into an event's data, see the moduledoc."
  @type answer :: :changeset | {:key, atom() | String.t()} | {module(), atom()}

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
    events = Enum.filter(Discovery.events(), &offered_key?(&1.event))
    twins = events |> Enum.map(&resource/1) |> Enum.uniq() |> Enum.reduce(%{}, &twins/2)

    found =
      for %{event: key} = found <- events, into: %{} do
        {key, entry(key, found, described[key], Map.get(twins, key, [key]))}
      end

    extra =
      for {key, given} <- described,
          not is_map_key(found, key),
          into: %{},
          do: {key, entry(key, nil, given, [key])}

    found
    |> Map.merge(extra)
    |> Map.merge(any_ways(Map.values(found)))
    |> Map.values()
    |> Enum.sort_by(& &1.key)
  end

  defp twins(nil, twins), do: twins
  defp twins(resource, twins), do: Map.merge(twins, ResourceEvents.twins(resource))

  defp any_ways(found) do
    for resource <- found |> Enum.map(& &1.resource) |> Enum.reject(&is_nil/1) |> Enum.uniq(),
        {type, covers} <- ResourceEvents.ways(resource),
        entry = any_way(resource, type, covers),
        into: %{},
        do: {entry.key, entry}
  end

  @doc "The event `key`, found or described, with its label translated."
  @spec fetch(String.t() | nil) :: {:ok, entry()} | :error
  def fetch(key) when is_binary(key) do
    case String.split(key, ":") do
      [app, thing, what] when is_map_key(@any_way, what) -> fetch_any_way(app, thing, what)
      _parts -> fetch_event(key)
    end
  end

  def fetch(_key), do: :error

  defp fetch_any_way(app, thing, what) do
    prefix = "#{app}:#{thing}:after_"
    type = Map.fetch!(@any_way, what)

    with true <- app not in @own,
         resource when not is_nil(resource) <-
           Enum.find_value(
             Discovery.events(),
             &(String.starts_with?(&1.event, prefix) && resource(&1))
           ),
         %{^type => covers} <- ResourceEvents.ways(resource) do
      {:ok, any_way(resource, type, covers)}
    else
      _unknown -> :error
    end
  end

  defp fetch_event(key) do
    with true <- offered_key?(key),
         given = Map.get(described(), key),
         found = found(key),
         true <- not is_nil(given) or not is_nil(found) do
      {:ok, entry(key, found, given, found |> resource() |> twins(%{}) |> Map.get(key, [key]))}
    else
      _unknown -> :error
    end
  end

  @doc "Whether some code fires `key`, or an extension described it."
  @spec known?(String.t()) :: boolean()
  def known?(key), do: match?({:ok, _entry}, fetch(key))

  @doc """
  The events a trigger on `key` taps: every `after_<action>` event of its kind for an "any way"
  key (`"cms_core:media:any_create"`, see "Any way, or one action"), an action's and its master's
  for either of the two, else `key` itself.
  """
  @spec covers(String.t()) :: [String.t()]
  def covers(key) do
    case fetch(key) do
      {:ok, %{covers: covers}} -> covers
      :error -> [key]
    end
  end

  @doc """
  The events a trigger may start on, for `site_id` (`nil`: every
  site's), as a picker's grouped options: `[{group, [{label, key}]}]`. A `:before` event nobody can
  answer is left out. `kept`, a key a trigger keeps that is no longer offered, stays among them under its key.
  """
  @spec options(String.t() | nil, String.t() | nil) :: [{String.t(), [{String.t(), String.t()}]}]
  def options(site_id, kept \\ nil) do
    extensions = MapSet.new(Extensions.installable(), & &1.app)
    all = all()
    stood_for = Enum.flat_map(all, & &1.instead_of)

    offered =
      for entry <- all,
          entry.kind != :before or entry.answer != nil,
          entry.key not in stood_for,
          event_shaped?(entry.key),
          not second_name?(entry) or entry.key == kept,
          on_site?(entry, site_id, extensions),
          do: entry

    offered
    |> Enum.sort_by(&rank/1)
    |> Enum.group_by(& &1.group, &{choice(&1), &1.key})
    |> Enum.sort_by(fn {group, _choices} -> group end)
    |> keep(kept, Enum.any?(offered, &(&1.key == kept)))
  end

  # The master's name of an act its own entry stands for already.
  defp second_name?(%{key: key, covers: [first, key]}), do: first != key
  defp second_name?(_entry), do: false

  # A plugin point that collects parts ("agent:operations", "dashboard:widgets") or one named as a
  # module is not something that happened; an event reads "app:thing:what", in lower case.
  defp event_shaped?(key) do
    case String.split(key, ":") do
      [_app, _thing, _what | _rest] = parts -> "" not in parts and String.downcase(key) == key
      _short -> false
    end
  end

  # Within its group: what happened however it came about, then each action, then what waits for an
  # answer, in the same order.
  defp rank(%{answer: nil} = entry), do: {0, place(entry)}
  defp rank(entry), do: {1, place(entry)}

  defp place(%{among?: true}), do: -1
  defp place(%{key: key}), do: Map.get(@rank, key |> String.split(":") |> List.last(), 4)

  defp keep(options, nil, _offered?), do: options
  defp keep(options, _kept, true), do: options
  defp keep(options, kept, false), do: options ++ [{gettext("No longer offered"), [{kept, kept}]}]

  # What a person picks between: an event that waits for its answer says that nobody can be asked.
  defp choice(%{answer: nil} = entry), do: "#{entry.label} · #{entry.key}"

  defp choice(entry),
    do:
      gettext("{$event}. Answers at once, so it cannot ask a person",
        event: entry.label
      ) <> " · #{entry.key}"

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

  @doc """
  The resource whose record event `key` hands, and where in the event's data that record stands: `[]`
  for an event that hands the record itself, `["post"]` for one that hands it under a name (its `id`
  path, when it says whose event it is, `among`). nil for an event of no known record.
  """
  @spec record(String.t() | nil) :: {module(), [String.t()]} | nil
  def record(key) do
    case fetch(key) do
      {:ok, %{resource: resource}} when resource != nil ->
        {resource, []}

      {:ok, %{among?: true, id: [_name | _inner] = path}} ->
        with %{among: among} <- described()[key],
             %{} = found <-
               Enum.find(Discovery.events(), &String.starts_with?(&1.event, among <> ":after_")),
             resource when resource != nil <- resource(found) do
          {resource, Enum.map(path, &to_string/1)}
        else
          _not_known -> nil
        end

      _no_record ->
        nil
    end
  end

  @doc "How event `key` is answered (`t:answer/0`), nil for one nobody waits for an answer of, or no event."
  @spec answer(String.t() | nil) :: answer() | nil
  def answer(key) do
    case fetch(key) do
      {:ok, %{answer: answer}} -> answer
      :error -> nil
    end
  end

  @doc "Whether a workflow answers event `key` inside the action that asks (see the moduledoc)."
  @spec answering?(String.t() | nil) :: boolean()
  def answering?(key), do: answer(key) != nil

  @doc """
  The event that tells what the answering event `key` asks about once it is done, with the words of
  the button that starts there instead: the one its extension names (`after`), else the
  `after_<action>` of the resource's own action. nil when there is none.
  """
  @spec told_after(String.t() | nil) :: %{event: entry(), once: String.t()} | nil
  def told_after(key) do
    with {:ok, %{answer: answer, resource: resource} = asked} when answer != nil <- fetch(key),
         given = Map.get(described(), key, %{}),
         told when is_binary(told) <- given[:after] || told_of(resource, asked.key),
         {:ok, %{answer: nil} = event} <- fetch(told) do
      %{event: event, once: once(given, event)}
    else
      _none -> nil
    end
  end

  defp told_of(nil, _key), do: nil
  defp told_of(resource, key), do: ResourceEvents.told_after(resource, key)

  defp once(%{once: "" <> words}, _event), do: Gettext.gettext(MishkaCmsCore.Gettext, words)

  defp once(_given, %{covers: [key | _master]} = event) do
    [_app, thing, what] = String.split(key, ":", parts: 3)
    thing = thing |> humanise() |> String.downcase()

    case what do
      "after_create" ->
        gettext("Start once the {$thing} is created instead", thing: thing)

      "after_update" ->
        gettext("Start once the {$thing} is changed instead", thing: thing)

      "after_save" ->
        gettext("Start once the {$thing} is created or changed instead", thing: thing)

      "after_destroy" ->
        gettext("Start once the {$thing} is removed instead", thing: thing)

      "after_publish" ->
        gettext("Start once the {$thing} is published instead", thing: thing)

      _another ->
        gettext(~s(Start with "{$event}" instead), event: event.label)
    end
  end

  @doc """
  Whether event `key` waits for an answer when a site admin writes and is not fired when a master does
  (`MishkaAutomation.Hooks.ResourceEvents.master_unasked?/2`).
  """
  @spec master_unasked?(String.t() | nil) :: boolean()
  def master_unasked?(key) do
    case fetch(key) do
      {:ok, %{resource: resource, answer: :changeset, key: key}} when resource != nil ->
        ResourceEvents.master_unasked?(resource, key)

      _asked ->
        false
    end
  end

  @doc """
  What the fields of event `key` hold, by name: the values a field may have and the one a new record
  starts with ("pending, approved, spam; a new one is pending"), else what its resource says of it.
  Only for text fields that say more than their name.
  """
  @spec field_words(String.t()) :: %{optional(String.t()) => String.t()}
  def field_words(key) do
    case fetch(key) do
      {:ok, %{resource: resource, fields: [_one | _more] = fields}} when resource != nil ->
        for %{name: name} = attribute <- visible(resource),
            to_string(name) in fields,
            words = field_words_of(attribute),
            into: %{},
            do: {to_string(name), words}

      _no_record ->
        %{}
    end
  end

  defp field_words_of(attribute) do
    case {values_of(attribute), attribute} do
      {[_one | _more] = values, %{default: new}} -> Enum.join(values, ", ") <> new(new)
      {[], %{type: Ash.Type.String, description: "" <> words}} -> words
      _else -> nil
    end
  end

  # Told so that nobody starts on a new record only when it is what nothing has made it yet.
  defp new(value) when is_atom(value) and value not in [nil, true, false],
    do: "; a new one is #{value}"

  defp new(_none), do: ""

  @doc """
  The values field `field` of event `key` may have, as texts: `[]` when it may have any, or when
  they are not known.
  """
  @spec field_values(String.t(), String.t()) :: [String.t()]
  def field_values(key, field) do
    with {:ok, %{resource: resource, fields: fields}} when resource != nil <- fetch(key),
         true <- field in fields,
         %{} = attribute <- Enum.find(visible(resource), &(to_string(&1.name) == field)) do
      values_of(attribute)
    else
      _not_known -> []
    end
  end

  defp values_of(%{type: Ash.Type.Atom, constraints: constraints}),
    do: constraints |> Keyword.get(:one_of) |> List.wrap() |> Enum.map(&to_string/1)

  defp values_of(%{type: type}) when is_atom(type) do
    case Code.ensure_loaded?(type) and function_exported?(type, :values, 0) do
      true -> Enum.map(type.values(), &to_string/1)
      false -> []
    end
  end

  defp values_of(_attribute), do: []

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
    Logger.warning("dropped a malformed trigger event #{Raised.entry(given)}")
    []
  end

  defp found(key) do
    case Discovery.fetch(key) do
      {:ok, found} -> found
      :error -> nil
    end
  end

  defp entry(key, found, given, covers) do
    parts = String.split(key, ":")
    resource = resource(found)
    kind = kind(List.last(parts))

    %{
      key: key,
      label: covers |> hd() |> String.split(":") |> label(given, resource),
      group: given |> among() |> Kernel.||(parts) |> group(),
      among?: among(given) != nil,
      kind: kind,
      apps: (found && found.apps) || [],
      resource: resource,
      fields: fields_of(given, resource, kind),
      id: given && Map.get(given, :id),
      covers: covers,
      instead_of: given |> Kernel.||(%{}) |> Map.get(:instead_of, []) |> List.wrap(),
      answer: answer(key, given, resource)
    }
  end

  defp among(%{among: resource}) when is_binary(resource), do: String.split(resource <> ":", ":")
  defp among(_given), do: nil

  defp answer(_key, %{answer: :changeset}, _resource), do: :changeset
  defp answer(_key, %{answer: {part, name}}, _resource) when is_atom(part), do: {part, name}

  defp answer(key, _given, resource) when not is_nil(resource) do
    case key in ResourceEvents.asks(resource) do
      true -> :changeset
      false -> nil
    end
  end

  defp answer(_key, _given, _resource), do: nil

  defp any_way(resource, type, covers) do
    key = ResourceEvents.named(resource, "any_#{type}")
    [_app, thing, _what] = parts = String.split(key, ":")

    apps =
      case Discovery.fetch(hd(covers)) do
        {:ok, %{apps: apps}} -> apps
        :error -> List.wrap(Application.get_application(resource))
      end

    %{
      key: key,
      label: any_way_label(type, humanise(thing)),
      group: group(parts),
      among?: false,
      kind: :after,
      apps: apps,
      resource: resource,
      fields: fields_of(nil, resource, :after),
      id: nil,
      covers: covers,
      instead_of: [],
      answer: nil
    }
  end

  defp any_way_label(:create, thing), do: gettext("{$thing}: created (any way)", thing: thing)
  defp any_way_label(:update, thing), do: gettext("{$thing}: changed (any way)", thing: thing)
  defp any_way_label(:destroy, thing), do: gettext("{$thing}: removed (any way)", thing: thing)

  defp offered_key?(key), do: hd(String.split(key, ":")) not in @own

  defp resource(%{modules: modules}), do: Enum.find(modules, &Info.resource?/1)
  defp resource(nil), do: nil

  defp label(_parts, %{label: label}, _resource),
    do: Gettext.gettext(MishkaCmsCore.Gettext, label)

  defp label([_app, thing, "after_save"], nil, resource) when not is_nil(resource),
    do: gettext("{$thing}: created or changed (any way)", thing: humanise(thing))

  defp label([_app, thing, "after_" <> action] = parts, nil, resource)
       when not is_nil(resource) do
    case Enum.any?(Info.actions(resource), &(Atom.to_string(&1.name) == action)) do
      true ->
        gettext("{$thing}: after {$action} (one action)", thing: humanise(thing), action: action)

      false ->
        label(parts, nil, nil)
    end
  end

  defp label([_app, thing, "before_" <> action], nil, resource) when not is_nil(resource),
    do:
      gettext("{$thing}: before {$action}",
        thing: humanise(thing),
        action: action
      )

  defp label([_app, thing, what | _rest], nil, _resource),
    do: "#{humanise(thing)}: #{humanise(what)}"

  defp label([app, what], nil, _resource), do: "#{Extensions.humanise(app)}: #{humanise(what)}"
  defp label(_parts, nil, _resource), do: ""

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

  defp fields_of(_given, resource, kind) when kind in [:after, :before], do: names(resource)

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
    origin = Origin.of_meta(meta)

    MishkaAutomation.signal_triggers!(
      key,
      %{
        type: "event",
        event_id: event_id(key, record),
        payload: fields(record),
        touched: touched(key, record, meta),
        writer: record |> site_id(meta) |> Limits.visitor(meta),
        origin: origin,
        depth: origin && Origin.next_depth(origin)
      },
      tenant: site_id(record, meta),
      context: @engine
    )
  end

  @doc """
  The marks of the words the event `key` hands over (`MishkaAutomation.Guard.Words`), from what its extension
  said of it (`words:`, `:outside` or `:ours`), else from who did it (`meta.actor`):

    * somebody who is no staff of the site: theirs, with their name;
    * staff or a workflow that made the record: none;
    * nobody signed in who made it, or anybody who changed or removed it: from outside when the record is
      of a kind a visitor may make, such as a comment, since it holds what the visitor wrote.

  It asks no query: whether a visitor may make one is read from the resource's own policies. An event with a
  plain map that names nobody is from outside, unless its extension said that its words are the site's own.
  """
  @spec touched(String.t(), term(), map() | nil) :: [Words.mark()]
  def touched(key, record, meta) do
    case words(key) do
      :ours -> []
      :outside -> [Words.mark("event", by(meta))]
      nil -> by_whom(key, record, meta || %{})
    end
  end

  @doc """
  Whose words the event `key` is said to hand over, by its extension or, for one the CMS fires itself, by where its
  name begins; nil when nobody said it.

      iex> MishkaAutomation.Triggers.Events.words("runtime:compile:after_page")
      :ours
      iex> MishkaAutomation.Triggers.Events.words("web:request:redirected")
      :outside
      iex> MishkaAutomation.Triggers.Events.words("shop:order:paid")
      nil
  """
  @spec words(String.t()) :: :ours | :outside | nil
  def words(key) do
    case described()[key] do
      %{words: words} when words in [:ours, :outside] ->
        words

      _unsaid ->
        Enum.find_value(@cms, fn {start, words} -> String.starts_with?(key, start) && words end)
    end
  end

  @doc "Whether the event `key` may hand over words from outside, told before it is heard (`touched/3`). No query."
  @spec may_bring?(String.t() | nil, String.t() | nil) :: boolean()
  def may_bring?(key, site_id) when is_binary(key) do
    case {words(key), record(key)} do
      {nil, {resource, _where}} -> visitors?(resource, site_id)
      {nil, nil} -> visitors?(nil, site_id)
      {words, _record} -> words == :outside
    end
  end

  def may_bring?(_no_event, _site_id), do: false

  defp by_whom(key, record, meta) do
    site_id = site_id(record, meta)
    resource = resource_of(record)
    ours? = Origin.of_meta(meta) != nil or Caller.staff_of?(meta[:actor], site_id)

    cond do
      meta[:actor] && not Caller.staff_of?(meta[:actor], site_id) ->
        [Words.mark("event", by(meta))]

      ours? and made?(key, resource) ->
        []

      visitors?(resource, site_id) ->
        [Words.mark("event")]

      true ->
        []
    end
  end

  defp by(%{actor: %{email: _email} = actor}), do: People.display(actor)
  defp by(_nobody), do: nil

  # Whether the event is of an action that makes a record, or of no record. One of any save may be a change of it.
  defp made?(_key, nil), do: true

  defp made?(key, resource) do
    case key |> String.split(":") |> List.last() do
      "any_create" -> true
      "after_" <> action -> makes?(resource, action)
      "before_" <> action -> makes?(resource, action)
      _of_its_own -> false
    end
  end

  defp makes?(resource, action),
    do: Enum.any?(creates(resource), &(Atom.to_string(&1.name) == action))

  defp creates(resource), do: resource |> Info.actions() |> Enum.filter(&(&1.type == :create))

  defp resource_of(%Ash.Changeset{resource: resource}), do: resource

  defp resource_of(%resource{}),
    do: if(Info.resource?(resource), do: resource)

  defp resource_of(_plain), do: nil

  # Of no record nobody knows who wrote it.
  defp visitors?(nil, _site_id), do: true

  # A changeset with no input: no change of the action runs, only its policies are read.
  defp visitors?(resource, site_id) do
    changeset = resource |> Ash.Changeset.new() |> Ash.Changeset.set_tenant(site_id)
    visitor = [actor: nil]

    resource
    |> creates()
    |> Enum.any?(
      &Ash.can?(%{changeset | action: &1, action_type: :create}, visitor[:actor],
        run_queries?: false
      )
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

  defp record_site(%Ash.Changeset{tenant: site_id}) when is_binary(site_id), do: site_id

  defp record_site(%Ash.Changeset{attributes: attributes, data: data}),
    do: record_site(attributes) || record_site(Map.take(data, [:site_id]))

  defp record_site(%{site_id: site_id}) when is_binary(site_id), do: site_id
  defp record_site(%{"site_id" => site_id}) when is_binary(site_id), do: site_id
  defp record_site(_record), do: nil

  @doc """
  The id of one event, which the trigger's dedupe compares: `"<key>:<id>:<changed at>"` with the
  record's id and its last change in microseconds. For a plain map it is the record the event's
  `id` path names (`[:order]`), else the first value of the map, by key, that has an `id`, never
  its `actor`, who may do the same to many records; `nil` when none has one.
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
    |> Map.drop([:actor, "actor"])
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

  @doc "The names of `fields/1` of a record of `resource`, less its relationships, seldom loaded."
  @spec names(module()) :: [String.t()]
  def names(resource), do: for(attribute <- visible(resource), do: to_string(attribute.name))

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
