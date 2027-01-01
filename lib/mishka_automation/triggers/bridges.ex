# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.Bridges do
  @moduledoc """
  Turns a telemetry event or a PubSub message into a named signal (`MishkaAutomation.signal/4`),
  so a workflow whose start is "A signal" starts on it with no code in the extension that sent
  it. Only what a developer lists is heard: nothing else is attached or subscribed.

  List them in config:

      config :mishka_automation, :signal_bridges, [
        %{name: "blog.post_published", telemetry: [:my_blog, :post, :published]},
        %{name: "shop.order_paid", pubsub: "shop:orders", site_key: :store_site_id}
      ]

  or attach one from an extension's own application start with `attach/1`, and take it off with
  `detach/1`. Each one is a `MishkaAutomation.Triggers.Bridges.Bridge`:

    * `name`: the signal it sends, as a trigger's "Which signal" names it;
    * `telemetry` (an event name) or `pubsub` (a topic on `MishkaCmsCore.PubSub`), one of them;
    * `site_key`: where the site is read from the event's metadata or the message
      (`:site_id` when not given);
    * `words`: `:outside` when the event holds what a visitor wrote, so the run it starts is handled
      with the care words from outside ask for (`MishkaAutomation.Guard.Words`). An event with no site is dropped, since a signal is one site's.

  The payload a run gets as its input is the event's metadata and measurements, or the message
  (a `Phoenix.Socket.Broadcast`'s payload, an Ash notification's record, or a map), as plain
  data: a record's public fields, dates as text, and no process ids, references or functions.

  Automation's own telemetry (`[:mishka_cms, :automation_*]`) and topics (`automation:*`) are
  refused, so a run can never start the run that started it.

  ## Cost

  The emitter never waits: a telemetry handler and the PubSub listener only read the site and
  hand the signal to a task under `MishkaAutomation.Triggers.Bridges.Tasks`, where the read of
  the listening triggers (one indexed query) and their jobs happen. Pick events that happen at
  business pace (an order paid), not per request or per query.

  ## Telemetry

    * `[:mishka_cms, :automation_bridge, :sent]` after a bridge sent its signal, with `:name`,
      `:site_id` and `:source` (`:telemetry` or `:pubsub`); measurement `:triggers` (how many
      heard it).
    * `[:mishka_cms, :automation_bridge, :no_site]` when an event had no site, with `:name` and
      `:source`.
  """

  use GenServer

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaAutomation.Resources.Actions.SignalTriggers
  alias MishkaAutomation.Triggers.Events

  @tasks MishkaAutomation.Triggers.Bridges.Tasks
  @pubsub MishkaCmsCore.PubSub

  defmodule Bridge do
    @moduledoc """
    One bridge of `MishkaAutomation.Triggers.Bridges`: a valid signal name, exactly one source
    (a telemetry event, a list of atoms, or a PubSub topic), and never Automation's own events
    (`check/1`, its main validator).
    """
    use GuardedStruct

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :name, String.t(),
        enforce: true,
        derives:
          "sanitize(trim, downcase) validate(string, max_len=120, regex=^[a-z0-9_]+(\\.[a-z0-9_]+)*$)"

      field :telemetry, list(atom()), derives: "validate(list)"
      field :pubsub, String.t(), derives: "validate(string, not_empty_string, max_len=200)"
      field :site_key, atom(), default: :site_id, derives: "validate(atom)"

      field :words, atom(),
        default: :passes,
        derives: "validate(enum=Atom[outside::passes])",
        doc:
          "`:outside` when its event holds what a visitor wrote (`MishkaAutomation.Guard.Words`)."
    end

    @doc false
    def check(attrs) do
      case source(Map.get(attrs, :telemetry), Map.get(attrs, :pubsub)) do
        :ok -> {:ok, attrs}
        {:error, message} -> {:error, %{field: :telemetry, action: :source, message: message}}
      end
    end

    defp source(nil, nil),
      do: {:error, "A bridge listens on a telemetry event or a PubSub topic."}

    defp source(event, topic) when not is_nil(event) and not is_nil(topic),
      do: {:error, "A bridge listens on a telemetry event or a PubSub topic, not both."}

    defp source([:mishka_cms, part | _rest] = event, nil) when is_atom(part) do
      case to_string(part) do
        "automation" <> _rest -> {:error, "Automation's own telemetry cannot start a workflow."}
        _other -> source(tl(event), nil)
      end
    end

    defp source([_ | _] = event, nil) do
      case Enum.all?(event, &is_atom/1) do
        true -> :ok
        false -> {:error, "A telemetry event is a list of atoms."}
      end
    end

    defp source(nil, "automation:" <> _rest),
      do: {:error, "Automation's own topics cannot start a workflow."}

    defp source(nil, topic) when is_binary(topic), do: :ok
    defp source(_event, _topic), do: {:error, "A telemetry event is a list of atoms."}
  end

  @doc "The supervisor children: the task supervisor the signals are sent under, then the listener."
  @spec children() :: [Supervisor.child_spec() | {module(), term()}]
  def children, do: [{Task.Supervisor, name: @tasks}, __MODULE__]

  @doc false
  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Builds a bridge (`MishkaAutomation.Triggers.Bridges.Bridge`) from a map or a keyword list."
  @spec build(map() | keyword()) :: {:ok, Bridge.t()} | {:error, term()}
  def build(attrs) when is_list(attrs), do: attrs |> Map.new() |> build()
  def build(attrs) when is_map(attrs), do: Bridge.builder(attrs)

  @doc """
  Attaches a bridge now (at an extension's start, or in a test): a telemetry handler, or a
  subscription of the listener. Answers the checked bridge.
  """
  @spec attach(map() | keyword()) :: {:ok, Bridge.t()} | {:error, term()}
  def attach(attrs) do
    with {:ok, bridge} <- build(attrs) do
      GenServer.call(__MODULE__, {:attach, bridge})
    end
  end

  @doc "Takes the bridge named `name` off."
  @spec detach(String.t()) :: :ok
  def detach(name), do: GenServer.call(__MODULE__, {:detach, name})

  @doc "The names of the signals this node's bridges send."
  @spec names() :: [String.t()]
  def names, do: GenServer.call(__MODULE__, :names)

  @impl GenServer
  def init(:ok) do
    bridges =
      :mishka_automation
      |> Application.get_env(:signal_bridges, [])
      |> Enum.flat_map(&configured/1)

    {:ok, Enum.reduce(bridges, %{}, &on/2)}
  end

  defp configured(attrs) do
    case build(attrs) do
      {:ok, bridge} ->
        [bridge]

      {:error, errors} ->
        Logger.warning(
          "automation: a signal bridge was left out: #{Raised.entry(attrs)}, #{Raised.kinds(errors)}"
        )

        []
    end
  end

  @impl GenServer
  def handle_call({:attach, bridge}, _from, state) do
    new_state = state |> off(bridge.name) |> then(&on(bridge, &1))
    {:reply, {:ok, bridge}, new_state}
  end

  def handle_call({:detach, name}, _from, state), do: {:reply, :ok, off(state, name)}
  def handle_call(:names, _from, state), do: {:reply, Map.keys(state), state}

  @impl GenServer
  def handle_info(message, state) do
    for {_name, %Bridge{pubsub: topic} = bridge} <- state,
        topic == topic_of(message, topic),
        do: heard(bridge, unwrap(message), :pubsub)

    {:noreply, state}
  end

  defp topic_of(%Phoenix.Socket.Broadcast{topic: topic}, _topic), do: topic
  defp topic_of(_message, topic), do: topic

  defp on(%Bridge{telemetry: [_ | _] = event} = bridge, state) do
    :ok = :telemetry.attach(handler(bridge.name), event, &__MODULE__.handle_event/4, bridge)
    Map.put(state, bridge.name, bridge)
  end

  defp on(%Bridge{pubsub: topic} = bridge, state) do
    :ok = Phoenix.PubSub.subscribe(@pubsub, topic)
    Map.put(state, bridge.name, bridge)
  end

  defp off(state, name) do
    case Map.pop(state, name) do
      {nil, state} ->
        state

      {%Bridge{telemetry: [_ | _]}, rest} ->
        :telemetry.detach(handler(name))
        rest

      {%Bridge{pubsub: topic}, rest} ->
        left(rest, topic)
    end
  end

  defp left(rest, topic) do
    case Enum.any?(rest, fn {_name, other} -> other.pubsub == topic end) do
      true ->
        rest

      false ->
        Phoenix.PubSub.unsubscribe(@pubsub, topic)
        rest
    end
  end

  defp handler(name), do: {__MODULE__, name}

  @doc false
  def handle_event(_event, measurements, metadata, bridge),
    do: heard(bridge, Map.merge(metadata, measurements), :telemetry)

  defp heard(bridge, data, source) do
    case site(data, bridge.site_key) do
      nil ->
        :telemetry.execute([:mishka_cms, :automation_bridge, :no_site], %{}, %{
          name: bridge.name,
          source: source
        })

      site_id ->
        payload = payload(data)

        {:ok, _pid} =
          Task.Supervisor.start_child(@tasks, fn -> send!(bridge, site_id, payload, source) end)

        :ok
    end
  end

  defp send!(bridge, site_id, payload, source) do
    triggers = SignalTriggers.signal(site_id, bridge.name, payload, words: bridge.words)

    :telemetry.execute([:mishka_cms, :automation_bridge, :sent], %{triggers: triggers}, %{
      name: bridge.name,
      site_id: site_id,
      source: source
    })
  end

  defp unwrap(%Phoenix.Socket.Broadcast{payload: payload}), do: unwrap(payload)
  defp unwrap(%Ash.Notifier.Notification{data: data}), do: data
  defp unwrap({_tag, %{} = data}), do: data
  defp unwrap(%{} = data), do: data
  defp unwrap(_message), do: %{}

  defp site(%{} = data, key), do: Map.get(data, key) || Map.get(data, to_string(key))

  @doc "What a bridged event hands a run as its input: plain data only."
  @spec payload(term()) :: map()
  def payload(%_{} = record) do
    case Ash.Resource.Info.resource?(record.__struct__) do
      true -> Events.fields(record)
      false -> record |> Map.from_struct() |> payload()
    end
  end

  def payload(%{} = data) do
    for {key, value} <- data,
        (plain = plain(value)) != :drop,
        into: %{},
        do: {to_string(key), plain}
  end

  def payload(_other), do: %{}

  defp plain(%DateTime{} = at), do: DateTime.to_iso8601(at)
  defp plain(%NaiveDateTime{} = at), do: NaiveDateTime.to_iso8601(at)
  defp plain(%Date{} = at), do: Date.to_iso8601(at)
  defp plain(%Decimal{} = number), do: Decimal.to_string(number)
  defp plain(%Ash.CiString{} = text), do: to_string(text)
  defp plain(%_{}), do: :drop
  defp plain(%{} = map), do: payload(map)

  defp plain(list) when is_list(list),
    do: for(value <- list, (plain = plain(value)) != :drop, do: plain)

  defp plain(value)
       when is_binary(value) or is_number(value) or is_boolean(value) or is_nil(value),
       do: value

  defp plain(atom) when is_atom(atom), do: to_string(atom)
  defp plain(_pid_ref_fun_port_or_tuple), do: :drop
end
