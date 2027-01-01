# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepType.SendMessage do
  @moduledoc """
  Sends one message through a channel a site admin made (#191, `MishkaAutomation.Channel`):
  "Send a message to a channel", in the Messages family. One step type serves every channel of
  the site; the step names the channel by its key (`custom.<slug>`), and a developer's channel
  plugin still brings its own typed step.

  Its channel may also be a room of the site's chats, or the chat that started the run
  (`MishkaAutomation.StepType.SendMessage.Room`): then the message goes in the room's queue, once for the
  step, with no connection and no request of its own.

  Its `to`, `subject` and `text` may hold `{{path}}` placeholders, filled from the run first
  (`"Order {{input.id}} is late"`). The channel's body is then filled with those three values as
  JSON (`{{text}}`, `{{to}}`, `{{subject}}`, `MishkaAutomation.StepType.Helpers.written_body/2`), so
  a quote in a message stays inside its string, and a placeholder a run's value holds is never
  filled again.

  The request is the HTTP step's own (`MishkaAutomation.StepType.Http.run/2`): the channel's
  connection signs it while it runs, it goes only to the connection's address plus the channel's
  path, an address inside the network is refused, the connection's "Who may use it" and calls a
  minute hold, and the call is kept on the connection's page. The secret is never in the settings,
  the output or the log.

  It reaches outside the site and a repeat may send twice (`repeat: :unsafe`), so a step of it is
  tried once. A channel whose service honours a key (`key_header`) gets the step's key in that
  header, and its step is tried again as its retry rule says (`repeat_on/2`, one read, only once a
  step failed). A sandbox run writes the request down (`preview/2`) and sends nothing. One read
  of the channel per step, then the connection's own reads.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :sent]` once a step is done with its channel, with
      `:site_id`, `:run_id`, `:channel` (its key) and `:outcome`: `:sent`, `:failed` (the
      request failed or was refused) or `:missing` (the site has no channel of that key).
  """

  use MishkaAutomation.StepType,
    key: "cms.send_message",
    label: "Send a message to a channel",
    summary: "Sends one message through a channel of this site, with its connection.",
    kind: :tool,
    effect: :outside,
    repeat: :unsafe,
    outcomes: ["sent"],
    settings: MishkaAutomation.StepType.SendMessage.Settings

  import MishkaCmsCore.Localized, only: [plain: 3]

  require Ash.Query

  alias MishkaAutomation.Channel
  alias MishkaAutomation.Engine.Lines
  alias MishkaAutomation.Settings.Channels
  alias MishkaAutomation.StepType.{Helpers, Http, Made}
  alias MishkaAutomation.StepType.SendMessage.Room
  alias MishkaAutomation.Tools.Handed

  @impl MishkaAutomation.StepType
  @doc "Other names people know it by."
  def asked_by, do: "Slack, Discord, Telegram, chat, post, SMS"

  @sent [:mishka_cms, :automation_channel, :sent]

  defmodule Settings do
    @moduledoc "The channel by its key, whom the message is for, its subject and its text; `{{path}}` takes a value of the run."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :channel, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=80)"

      field :to, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=320])"

      field :subject, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=200])"

      field :text, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"
    end
  end

  defmodule Output do
    @moduledoc "What a Send a message step hands on: the channel and how its service answered."
    use GuardedStruct

    guardedstruct do
      field :channel, String.t(), derives: "validate(string)", doc: "The channel's key."
      field :status, integer(), derives: "validate(integer)", doc: "The status code, like 200."

      field :delivery, String.t(),
        derives: "validate(optional=[string])",
        doc: "The id of the message in its room's queue, for a room of a chat."

      field :body, any(), doc: "The service's answer: text, or decoded when it is JSON."
      field :made, list(), derives: "validate(list)", doc: "The line a finished run lists."
    end
  end

  @doc "The telemetry event of a step done with its channel."
  @spec sent_event() :: [atom()]
  def sent_event, do: @sent

  @impl MishkaAutomation.StepType
  @doc "A channel of the site."
  def need, do: MishkaAutomation.Template.Channel.need()

  @impl MishkaAutomation.StepType
  @doc "The channel and the answer of its service."
  def output, do: Output

  @impl MishkaAutomation.StepType
  @doc """
  What a repeat of a step through its channel does on the site: `:keyed` when the channel's service
  honours a key and for a room, `:unsafe` when it does not, or the site has no such channel.
  """
  def repeat_on(%{"channel" => "room." <> _which}, _site_id), do: :keyed

  def repeat_on(settings, site_id) do
    case channel(site_id, settings["channel"]) do
      %Channel{key_header: header} when is_binary(header) -> :keyed
      _tried_once -> :unsafe
    end
  end

  @impl MishkaAutomation.StepType
  @doc "The words of its Setup's fields."
  def labels,
    do: %{
      channel: gettext("Channel"),
      to: gettext("To"),
      subject: gettext("Subject"),
      text: gettext("Text")
    }

  @impl MishkaAutomation.StepType
  @doc """
  The Setup's keys in the builder: Channel, a search picker of the site's channels by name, the
  rooms of its chats after them, then the settings' own.
  """
  @spec setup_keys(map()) :: [keyword()]
  def setup_keys(context) do
    channel = [
      name: :channel,
      type: :select,
      mode: :search,
      options:
        Channels.options(context[:site_id], context[:actor]) ++
          Room.options(context[:site_id], context[:actor]),
      label: gettext("Channel"),
      span: 2
    ]

    rest =
      Settings
      |> MishkaCmsCoreWeb.Forms.GuardedKeys.keys()
      |> Enum.reject(&(&1[:name] == :channel))

    [channel | rest]
  end

  @impl MishkaAutomation.StepType
  @doc "What to set up before a try: a channel the site does not have."
  def sandbox_warnings(%{channel: "room.here"}, _context), do: []

  def sandbox_warnings(%{channel: "room." <> _which} = settings, context) do
    case Room.fetch(context[:site_id], settings.channel, %{}) do
      nil -> [missing()]
      _room -> []
    end
  end

  def sandbox_warnings(settings, context) do
    case channel(context[:site_id], settings.channel) do
      nil -> [missing()]
      _channel -> []
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  The request a sandbox run writes down: the channel by its name, the connection by its name, the
  method, the path and the body filled from the run. No secret, and nothing is sent.
  """
  @spec preview(struct(), map()) :: map()
  def preview(%{channel: "room." <> _which} = settings, context) do
    data = context[:data] || %{}

    case Room.fetch(context[:site_id], settings.channel, data) do
      nil -> %{"channel" => settings.channel, "missing" => true}
      room -> %{"channel" => Room.name(room), "text" => settings |> values(data) |> Room.text()}
    end
  end

  def preview(settings, context) do
    values = values(settings, context[:data] || %{})

    with %Channel{} = channel <- channel(context[:site_id], settings.channel),
         {:ok, request} <- request(channel) do
      request
      |> Http.preview(Map.put(context, :data, values))
      |> Map.put("channel", to_string(channel.name))
    else
      _missing -> %{"channel" => settings.channel, "missing" => true}
    end
  end

  @impl MishkaAutomation.StepType
  @doc """
  The message as the card a person lets the step run on says it (#310): the channel by its name, whom
  it is for, its subject and its text, filled from the run, a secret hidden. Its mark covers the
  channel's request too, so a channel changed while the card waited is asked about again. nil for
  a channel the site does not have. One read, of the channel.
  """
  def card(%{channel: "room." <> _which} = settings, context) do
    data = context[:data] || %{}

    with %{} = room <- Room.fetch(context[:site_id], settings.channel, data),
         do: carded(Room.name(room), settings, data, room.id)
  end

  def card(settings, context) do
    with %Channel{} = channel <- channel(context[:site_id], settings.channel),
         {:ok, request} <- request(channel) do
      carded(to_string(channel.name), settings, context[:data] || %{}, Map.from_struct(request))
    else
      _missing -> nil
    end
  end

  defp carded(name, settings, data, way) do
    place = gettext("What it sends")
    message = said(name, values(settings, Lines.received(data)))

    %{
      prompt: plain("default", gettext_noop("A message through {$channel}"), channel: name),
      body: message |> Handed.lines(place) |> Enum.join("\n"),
      look: Handed.listed(message, place),
      handed: Handed.seal([settings.channel, way, values(settings, data)])
    }
  end

  defp said(channel, values) do
    for {name, value} <- [
          {gettext("Channel"), channel},
          {gettext("To"), values["to"]},
          {gettext("Subject"), values["subject"]},
          {gettext("Text"), values["text"]}
        ],
        value != "",
        do: {name, value}
  end

  @impl MishkaAutomation.StepType
  @doc "Nothing beside the `{{path}}` texts of its settings."
  def reads(_settings), do: []

  @impl Jido.Action
  # The room answers nobody (`MishkaAutomation.Channels.Reply`), and the run goes on without it.
  def run(%{settings: %{channel: "room." <> _which} = settings}, %{
        reply: %{"way" => "never"} = held
      }) do
    line = Made.line(gettext("No answer was sent"), held["why"])

    {:ok,
     %{
       outcome: "sent",
       output: %{"channel" => settings.channel, "delivery" => nil, "made" => [line]}
     }}
  end

  def run(%{settings: %{channel: "room." <> _which} = settings} = params, context) do
    data = Map.get(params, :input) || %{}
    meta = %{site_id: context[:site_id], run_id: context[:run_id], channel: settings.channel}

    with %{} = room <- Room.fetch(context[:site_id], settings.channel, data),
         {:ok, delivery} <-
           Room.send(
             room,
             values(settings, data),
             context[:key],
             Room.answering(settings.channel, data)
           ) do
      :telemetry.execute(@sent, %{}, Map.put(meta, :outcome, :sent))

      line = sent_line(context[:reply], Room.name(room))

      {:ok,
       %{
         outcome: "sent",
         output: %{"channel" => settings.channel, "delivery" => delivery, "made" => [line]}
       }}
    else
      nil ->
        :telemetry.execute(@sent, %{}, Map.put(meta, :outcome, :missing))
        {:error, %{message: missing(), retryable: false}}

      {:error, sentence} ->
        :telemetry.execute(@sent, %{}, Map.put(meta, :outcome, :failed))
        {:error, %{message: sentence, retryable: false}}
    end
  end

  def run(%{settings: settings} = params, context) do
    meta = %{site_id: context[:site_id], run_id: context[:run_id], channel: settings.channel}

    with %Channel{} = channel <- channel(context[:site_id], settings.channel),
         {:ok, request} <- request(channel, context[:key]) do
      %{settings: request, input: values(settings, Map.get(params, :input) || %{})}
      |> Http.run(context)
      |> answered(channel, meta)
    else
      _missing ->
        :telemetry.execute(@sent, %{}, Map.put(meta, :outcome, :missing))
        {:error, %{message: missing(), retryable: false}}
    end
  end

  defp answered({:ok, %{output: output} = answer}, channel, meta) do
    :telemetry.execute(@sent, %{}, Map.put(meta, :outcome, :sent))

    line =
      Made.line(
        plain("default", gettext_noop("A message was sent through {$channel}"),
          channel: to_string(channel.name)
        ),
        plain("default", gettext_noop("status {$status}"), status: output["status"])
      )

    sent = %{
      "channel" => Channel.key(channel),
      "status" => output["status"],
      "body" => output["body"],
      "made" => [line]
    }

    {:ok, %{answer | outcome: "sent", output: sent}}
  end

  defp answered(failed, _channel, meta) do
    :telemetry.execute(@sent, %{}, Map.put(meta, :outcome, :failed))
    failed
  end

  defp sent_line(%{"way" => "alone"}, room),
    do:
      Made.line(
        plain("default", gettext_noop("Answered in {$room} by itself"), room: room),
        plain("default", gettext_noop("in its queue"), [])
      )

  defp sent_line(_a_person_said_yes, room),
    do:
      Made.line(
        plain("default", gettext_noop("A message for {$room}"), room: room),
        plain("default", gettext_noop("in its queue"), [])
      )

  @doc """
  What a step with these stored `settings` says in the chat that started a run with `data`, its subject
  included; nil for a step that writes anywhere else.
  """
  @spec answer(map() | nil, map()) :: String.t() | nil
  def answer(stored, data) do
    with {:ok, %{channel: channel} = settings} <- Settings.builder(stored || %{}),
         true <- channel == Room.here() do
      settings |> values(data) |> Room.text()
    else
      _another_channel -> nil
    end
  end

  defp values(settings, data),
    do: %{
      "text" => Helpers.written(settings.text, data),
      "to" => Helpers.written(settings.to, data),
      "subject" => Helpers.written(settings.subject, data)
    }

  @doc """
  The HTTP step's settings a send through `channel` has, with `key` in the header its service reads
  a key in, when it honours one.
  """
  @spec request(Channel.t(), String.t() | nil) :: {:ok, struct()} | {:error, term()}
  def request(channel, key \\ nil),
    do:
      Http.Settings.builder(%{
        method: channel.method |> Atom.to_string() |> String.upcase(),
        connection: to_string(channel.connection),
        url: channel.path,
        body: channel.body,
        headers: keyed(channel.key_header, key),
        receiver: if(channel.key_header, do: "honours", else: "ignores")
      })

  defp keyed(header, key) when is_binary(header) and is_binary(key), do: %{header => key}
  defp keyed(_header, _key), do: %{}

  defp channel(site_id, key) when is_binary(site_id) do
    case Channel.slug_of(key) do
      nil ->
        nil

      slug ->
        Channel
        |> Ash.Query.filter(slug == ^slug)
        |> Ash.read_one!(tenant: site_id, authorize?: false)
    end
  end

  defp channel(_site_id, _key), do: nil

  @doc "What a step through a channel the site does not have says."
  @spec missing() :: String.t()
  def missing,
    do: gettext("This site has no such channel. Pick one of its channels in the step's Setup.")
end
