# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Practice do
  @moduledoc """
  The practice chat of a development site (#48): a chat platform that stands in for a real one, so
  an account is connected, heard and answered with no account anywhere and no network. A person
  plays everybody in it on its own page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Channels.Practice`), and
  `MishkaAutomation.Channels.Practice.World` is the server on its other side.

  It is a platform like any other (`MishkaAutomation.Channels.Platform`): it signs the time and the
  body with a secret the site makes, calls the site's own address, has a text limit, buttons, edits
  and messages for one person, and answers a send as the world says, a 429 with a time and a cut
  connection too. A production build does not have it: its hook adds nothing there
  (`MishkaCmsCore.Install.Seeds.production_build?/0`).
  """

  use MishkaAutomation.Channels.Platform,
    key: "practice",
    label: "Practice chat",
    summary: "A chat on this server alone, to try the bots without an account anywhere.",
    settings: MishkaAutomation.Channels.Practice.Settings,
    secrets: [:token],
    makes: [:signing],
    listens: [:webhook],
    hears: [:direct, :mention, :reply, :command, :press, :room, :added, :removed],
    text_limit: 1_000,
    button_limit: 8,
    room_gap_ms: 0,
    edits?: true,
    private?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.{Heard, Proof}
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomation.Channels.Practice.World
  alias MishkaAutomationWeb.Routes

  @time "x-practice-time"
  @signature "x-practice-signature"
  @kinds Map.new(Heard.kinds(), &{to_string(&1), &1})
  @rooms %{"direct" => :direct, "group" => :group, "channel" => :channel}

  @doc "A token of the practice chat, for the bot with `number`."
  @spec token(String.t()) :: String.t()
  def token(number) do
    secret = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)
    "practice-#{number}:#{secret}"
  end

  @doc "The name of a bot, as it was given."
  @spec username(String.t(), String.t()) :: String.t()
  def username(name, _number), do: name

  @doc "The body the practice chat sends for `event`: the event itself."
  @spec body(map(), map()) :: String.t()
  def body(event, _bot), do: event |> Map.delete("said") |> JSON.encode!()

  @doc "The headers of `body`: signed with the bot's secret, with a wrong one, or not at all."
  @spec headers(String.t(), String.t() | nil, atom() | nil) :: %{String.t() => String.t()}
  def headers(_body, _secret, :none), do: %{"content-type" => "application/json"}
  def headers(body, _secret, :wrong), do: signed(body, "another", DateTime.utc_now())
  def headers(body, secret, _right), do: signed(body, secret, DateTime.utc_now())

  @doc "The headers the practice chat sends with `body`, signed with `secret`."
  @spec signed(String.t(), String.t(), DateTime.t()) :: %{String.t() => String.t()}
  def signed(body, secret, at) do
    time = at |> DateTime.to_unix() |> to_string()

    signature =
      :hmac |> :crypto.mac(:sha256, secret, [time, ":", body]) |> Base.encode16(case: :lower)

    %{@time => time, @signature => signature, "content-type" => "application/json"}
  end

  @impl true
  def guide(account) do
    Guide.builder(%{
      arrive: gettext("Messages arrive by a webhook"),
      paste: gettext("the bot token"),
      time: gettext("about 1 minute"),
      lead: gettext("You make the bot in the practice chat. We set its address and check it."),
      proof:
        gettext(
          "The practice chat signs every request with a secret that only it and this site know. We check the signature, and refuse a request that is older than 5 minutes."
        ),
      header: "X-Practice-Signature: hmac_sha256(\"<time>:<body>\")",
      limits: [
        gettext("{$count} characters a message", count: 1_000),
        gettext("{$count} buttons a message", count: 8)
      ],
      ways: [
        %{
          key: "meant",
          title: gettext("Only what is meant for it"),
          text: gettext("In a group it gets commands, mentions, replies and button presses."),
          open: gettext("no connection kept open"),
          footer: gettext("Nothing keeps a connection open. It is on this server alone."),
          hears: hears(:no)
        },
        %{
          key: "every",
          title: gettext("Every message of its groups"),
          text:
            gettext("A message that is not for it is read, and dropped unless its room says so."),
          open: gettext("no connection kept open"),
          footer: gettext("Nothing keeps a connection open. It is on this server alone."),
          hears: hears(:dropped)
        }
      ],
      steps: steps(account)
    })
  end

  defp hears(every) do
    [
      %{text: gettext("Private chats"), answer: :yes},
      %{text: gettext("Commands meant for it"), answer: :yes},
      %{text: gettext("A mention in a group"), answer: :yes},
      %{text: gettext("Button presses on its cards"), answer: :yes},
      %{text: gettext("Every other message of a group"), answer: every}
    ]
  end

  defp steps(account) do
    [
      %{
        kind: :ack,
        title: gettext("Make a bot"),
        text:
          gettext("Open the practice chat and press \"Make a bot\". Copy the token it gives."),
        button: gettext("I have the token"),
        link: %{text: gettext("Open the practice chat"), to: Routes.practice_path()}
      },
      %{
        kind: :fields,
        title: gettext("Paste the token"),
        text: gettext("It is sealed when you save it and never shown again."),
        busy: gettext("Asking the practice chat who this token belongs to…"),
        fields: [
          %{key: "token", label: gettext("Bot token"), placeholder: "practice-1234:AAH…"}
        ]
      },
      %{
        kind: :auto,
        title: gettext("We set its address"),
        text: gettext("The practice chat sends every message for the bot to this address."),
        busy: gettext("Setting the address at the practice chat…"),
        code_title: gettext("The address"),
        code: account.address
      },
      %{
        kind: :wait,
        title: gettext("Say hello"),
        text: gettext("Write to the bot in the practice chat. We wait for the first message."),
        waiting: gettext("Waiting for your first message"),
        got: gettext("Got your first message"),
        link: %{text: gettext("Open the practice chat"), to: Routes.practice_path()},
        help: [
          gettext("Write to the bot in its private chat, or name it in a group."),
          gettext(
            "If nothing arrives after a minute, go one step back. We set the address again."
          )
        ]
      },
      %{
        kind: :rooms,
        title: gettext("Choose its rooms"),
        text: gettext("Add it to a group. Each room appears here by itself."),
        button: gettext("Finish")
      }
    ]
  end

  @impl true
  def verify(request, %{secrets: secrets}) do
    time = request.headers[@time]

    with :ok <- Proof.fresh(time, request.at),
         do: Proof.hmac(request.headers[@signature], secrets[:signing], [time, ":", request.body])
  end

  @impl true
  def heard(request, account) do
    case JSON.decode(request.body) do
      {:ok, %{"id" => _id, "kind" => kind} = event} when is_map_key(@kinds, kind) ->
        told(@kinds[kind], event, account)

      _unknown ->
        {:error, "The practice chat sent something it does not send."}
    end
  end

  # What names nobody is dropped before anything is kept, unless the account reads every message.
  defp told(:room, _event, %{way: way}) when way != "every", do: {:ok, []}

  defp told(kind, event, account) do
    with {:ok, heard} <- event |> said(kind, account) |> Heard.builder(), do: {:ok, [heard]}
  end

  defp said(event, kind, account) do
    %{
      event_id: event["id"],
      site_id: account.site_id,
      account_id: account.id,
      platform: account.platform,
      kind: kind,
      room: room(event["room"]),
      from: from(event["from"]),
      text: event["text"] || "",
      command: event["command"],
      press: press(event["press"]),
      message_id: event["message_id"],
      reply_to: event["reply_to"],
      handle: event["handle"],
      at: DateTime.from_unix!(event["at"], :millisecond)
    }
  end

  defp room(room),
    do: %{
      external_id: room["id"],
      name: room["name"],
      kind: Map.get(@rooms, room["kind"], :group),
      thread: room["thread"]
    }

  defp from(nil), do: nil
  defp from(from), do: %{external_id: from["id"], name: from["name"]}

  defp press(nil), do: nil
  defp press(press), do: %{action: press["action"], message_id: press["message_id"]}

  @impl true
  def check(%{secrets: %{token: token}}) do
    case World.who(token) do
      {:ok, bot} ->
        {:ok,
         %{external_id: bot.id, name: bot.name, found: [gettext("It is {$name}", name: bot.name)]}}

      :error ->
        {:error,
         gettext(
           "The practice chat does not know this bot token. Copy it again, or make a new one, and check it once more."
         )}
    end
  end

  @impl true
  def setup(%{secrets: secrets, address: address}) do
    :ok = World.point(secrets.token, address, secrets.signing)
    {:ok, [gettext("The address is set at the practice chat")]}
  end

  @impl true
  def teardown(%{secrets: %{token: token}}), do: World.point(token, nil, nil)
  def teardown(_no_token), do: :ok

  @impl true
  def render(message, _account) do
    parts =
      message.text |> String.graphemes() |> Enum.chunk_every(1_000) |> Enum.map(&Enum.join/1)

    {before, [last]} = Enum.split(parts, -1)

    Enum.map(before, &%{"text" => &1}) ++
      [
        %{
          "text" => last,
          "buttons" => Enum.map(message.buttons, &button/1),
          "reply_to" => message.reply_to,
          "thread" => message.thread,
          "only_for" => message.only_for,
          "wants_reply" => message.wants_reply
        }
      ]
  end

  defp button(button),
    do: %{
      "label" => button.label,
      "action" => button.action,
      "url" => button.url,
      "tone" => to_string(button.tone)
    }

  @impl true
  def send(payload, room, %{secrets: %{token: token}}),
    do: token |> World.send(room, payload) |> ended()

  @impl true
  def edit(payload, room, message_id, %{secrets: %{token: token}}),
    do: token |> World.edit(room, message_id, payload) |> ended()

  defp ended({:down, _why}), do: {:down, gettext("The practice chat is down.")}

  defp ended({:uncertain, _why}),
    do: {:uncertain, gettext("The practice chat did not answer, so it may have arrived.")}

  defp ended({:denied, _why}),
    do: {:denied, gettext("The practice chat does not know this bot token any more.")}

  defp ended({:refused, _why}),
    do: {:refused, gettext("The practice chat does not know this room.")}

  defp ended(sent_or_wait), do: sent_or_wait

  @impl true
  def link_hint(code, _account),
    do: %{
      text: gettext("Write /link {$code} to the bot in a private chat.", code: code),
      url: nil
    }
end
