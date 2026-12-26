# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Telegram do
  @moduledoc """
  Telegram, by a bot of the site's own (#47): the bot a person makes with BotFather, its private
  chats, its groups, and the channels it is an admin of. It is a platform like any other
  (`MishkaAutomation.Channels.Platform`), added by its hook, and a plugin of its own that a site may
  switch off (`plugin/0`), with one step type, `MishkaAutomation.Channels.Telegram.SendStep`.

    * Telegram calls the account's address and sends a secret, which only it and this site know, in
      the header `X-Telegram-Bot-Api-Secret-Token`. A request without it is refused before it is
      read. The header says nothing of the body, so Telegram itself is trusted for that.
    * It is asked for messages, button presses and the bot's own membership, and nothing else
      (`allowed_updates`). An update is read by `MishkaAutomation.Channels.Telegram.Update`.
    * In a group the bot hears what is meant for it, or every message (`way`). Which of the two it
      is lies with Telegram, in the bot's privacy mode, so the check reads it and says when the two
      do not agree.
    * A text goes as Telegram's HTML, cut to its 4,096 units (`MishkaAutomation.Channels.Marks`).
      What one person alone should read answers their press as a notice of their own, or is a
      message that only they see.

  Written against the documentation of the Bot API 10.5; no answer of the real service is recorded
  yet.
  """

  use MishkaAutomation.Channels.Platform,
    key: "telegram",
    label: "Telegram",
    summary:
      "People talk to your bot in Telegram, alone or in a group, and it posts in your channel.",
    plugin: "mishka_automation_telegram",
    settings: MishkaAutomation.Channels.Telegram.Settings,
    secrets: [:token],
    makes: [:header],
    listens: [:webhook],
    hears: [:direct, :mention, :reply, :command, :press, :room, :added, :removed],
    text_limit: 4_096,
    button_limit: 20,
    room_gap_ms: 1_000,
    edits?: true,
    private?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.{Marks, Proof}
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomation.Channels.Telegram.{Api, Update}

  @plugin "mishka_automation_telegram"
  @header "x-telegram-bot-api-secret-token"
  @updates ~w(message callback_query my_chat_member)
  @notice 200
  @styles %{yes: "success", no: "danger"}

  @doc ~s(The id of the plugin a site switches: `"mishka_automation_telegram"`.)
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  ## Connecting

  @impl true
  def guide(account) do
    Guide.builder(%{
      arrive: gettext("Messages arrive by a webhook"),
      paste: gettext("the bot token"),
      time: gettext("about 3 minutes"),
      lead:
        gettext(
          "You make the bot with BotFather, inside Telegram. We set its address and check it."
        ),
      proof:
        gettext(
          "A secret that only Telegram and this site know travels in a header of every request. A request without it is refused before it is read."
        ),
      header: "X-Telegram-Bot-Api-Secret-Token",
      limits: [
        gettext("{$count} characters a message", count: 4_096),
        gettext("64 bytes on a button"),
        gettext("about 1 message a second in a chat")
      ],
      ways: [meant(), every()],
      steps: steps(account)
    })
  end

  defp meant do
    %{
      key: "meant",
      title: gettext("Only what is meant for it"),
      text:
        gettext("Privacy mode stays on. In a group it gets commands, answers to it and buttons."),
      open: gettext("no connection kept open"),
      footer: gettext("Nothing keeps a connection open. Telegram calls this site."),
      hears: [
        %{text: gettext("Private chats"), answer: :yes},
        %{text: gettext("Commands meant for it"), answer: :yes},
        %{text: gettext("Answers to its messages"), answer: :yes},
        %{text: gettext("Button presses on its cards"), answer: :yes},
        %{text: gettext("A plain @mention in a group"), answer: :no},
        %{text: gettext("Every message of a group"), answer: :never}
      ]
    }
  end

  defp every do
    %{
      key: "every",
      title: gettext("Every message of its groups"),
      text: gettext("Privacy mode is off. A message that is not for it is read, then dropped."),
      needs:
        gettext(
          "Send /setprivacy to BotFather and choose Disable. Then take the bot out of the group and add it again."
        ),
      open: gettext("no connection kept open"),
      footer: gettext("Nothing keeps a connection open. Telegram calls this site."),
      hears: [
        %{text: gettext("Private chats"), answer: :yes},
        %{text: gettext("Commands meant for it"), answer: :yes},
        %{text: gettext("Answers to its messages"), answer: :yes},
        %{text: gettext("Button presses on its cards"), answer: :yes},
        %{text: gettext("A plain @mention in a group"), answer: :yes},
        %{text: gettext("Every other message of a group"), answer: :dropped}
      ]
    }
  end

  defp steps(account) do
    [
      %{
        kind: :ack,
        title: gettext("Make a bot with BotFather"),
        text:
          gettext(
            "Open BotFather in Telegram and send /newbot. Choose a name. It answers with a token."
          ),
        button: gettext("I have the token"),
        link: %{text: gettext("Open BotFather"), to: "https://t.me/BotFather"}
      },
      %{
        kind: :fields,
        title: gettext("Paste the token"),
        text: gettext("It is sealed when you save it and never shown again."),
        busy: gettext("Asking Telegram who this token belongs to…"),
        fields: [%{key: "token", label: gettext("Bot token"), placeholder: "123456789:AAH…"}]
      },
      %{
        kind: :auto,
        title: gettext("We set its address"),
        text: gettext("Telegram sends every message for the bot to this address, with a secret."),
        busy: gettext("Setting the address at Telegram…"),
        code_title: gettext("The address"),
        code: account.address
      },
      hello(account),
      %{
        kind: :rooms,
        title: gettext("Choose its rooms"),
        text:
          gettext(
            "Add it to a group, or make it an admin of a channel. Each room appears here by itself."
          ),
        button: gettext("Finish")
      }
    ]
  end

  defp hello(account) do
    step = %{
      kind: :wait,
      title: gettext("Say hello"),
      text: gettext("Open the bot in Telegram and press Start, or write to it."),
      waiting: gettext("Waiting for your first message"),
      got: gettext("Got your first message"),
      help: [
        gettext("Write to the bot in its private chat. In a group it hears commands only."),
        gettext(
          "This site has to be open to the internet over https, or Telegram cannot call it."
        ),
        gettext("If nothing arrives after a minute, go one step back. We set the address again.")
      ]
    }

    case account.name do
      "@" <> name -> Map.put(step, :link, %{text: "@" <> name, to: "https://t.me/" <> name})
      _unnamed -> step
    end
  end

  @impl true
  def check(%{secrets: %{token: token}} = account) do
    case Api.call(token, "getMe") do
      {:ok, %{"id" => id, "username" => name} = bot} ->
        {:ok,
         %{
           external_id: to_string(id),
           name: "@" <> name,
           found: [
             gettext("It is {$name}", name: "@" <> name),
             privacy(bot["can_read_all_group_messages"] == true, account.way == "every")
             | elsewhere(token, account)
           ]
         }}

      {:refused, %{code: code}} when code in [401, 404] ->
        {:error,
         gettext(
           "Telegram does not know this bot token. Copy it again from BotFather, or make a new one."
         )}

      _unanswered ->
        {:error, gettext("Telegram did not answer. Nothing was saved. Try again in a minute.")}
    end
  end

  # What Telegram says of the bot beside what the person chose.
  defp privacy(true, true),
    do:
      gettext(
        "Privacy mode is off: it reads every message of its groups and keeps only what is for it"
      )

  defp privacy(false, false),
    do: gettext("Privacy mode is on: in a group it sees only what is meant for it")

  defp privacy(false, true),
    do:
      gettext(
        "Privacy mode is still on, so in a group it sees only what is meant for it. Send /setprivacy to BotFather, choose Disable, and add the bot to its groups again."
      )

  defp privacy(true, false),
    do:
      gettext(
        "Privacy mode is off at Telegram, so it gets every message of its groups. We drop what is not meant for it."
      )

  # A bot has one address: connecting it here takes it from where it is used now.
  defp elsewhere(token, %{address: address}) do
    case Api.call(token, "getWebhookInfo") do
      {:ok, %{"url" => used}} when used not in ["", address] ->
        [gettext("It is used by another address now. The next step moves it to this site.")]

      _free ->
        []
    end
  end

  @impl true
  def setup(%{secrets: %{token: token, header: header}, address: address}) do
    case Api.call(token, "setWebhook", %{
           "url" => address,
           "secret_token" => header,
           "allowed_updates" => @updates
         }) do
      {:ok, _set} ->
        {:ok, [gettext("The address is set at Telegram")]}

      {:refused, %{said: said}} ->
        {:error, gettext("Telegram did not take the address: {$why}", why: said)}

      _unanswered ->
        {:error, gettext("Telegram did not answer. Try again in a minute.")}
    end
  end

  @impl true
  def teardown(%{secrets: %{token: token}}) do
    case Api.call(token, "deleteWebhook") do
      {:ok, _gone} -> :ok
      _kept -> {:error, gettext("Telegram did not take the address away.")}
    end
  end

  def teardown(_no_token), do: :ok

  ## Hearing

  @impl true
  def verify(request, %{secrets: secrets}),
    do: Proof.secret(request.headers[@header], secrets[:header])

  @impl true
  def heard(request, account) do
    with {:ok, %{} = update} <- JSON.decode(request.body),
         {:ok, heard} <- Update.heard(update, account, request.at) do
      {:ok, heard}
    else
      _not_read -> {:error, "Telegram sent something that is not an update."}
    end
  end

  ## Writing

  @impl true
  def render(%{only_for: person, handle: press} = message, _account)
      when is_binary(person) and is_binary(press) do
    text = message.text |> Marks.read() |> Enum.map_join(&words/1) |> String.slice(0, @notice)

    [
      %{
        "method" => "answerCallbackQuery",
        "callback_query_id" => press,
        "text" => text,
        "show_alert" => true
      }
    ]
  end

  # A press waits for its own answer, which says nothing here: the words come as a message.
  def render(%{wants_reply: wants, handle: press} = message, account)
      when is_binary(press) and not is_nil(wants),
      do: [
        %{"method" => "answerCallbackQuery", "callback_query_id" => press}
        | render(%{message | handle: nil}, account)
      ]

  def render(message, _account) do
    parts = message.text |> Marks.parts(4_096, &units/1) |> calling(message.calls)
    last = length(parts) - 1

    for {part, place} <- Enum.with_index(parts) do
      %{
        "method" => "sendMessage",
        "text" => Enum.map_join(part, &html/1),
        "parse_mode" => "HTML",
        "link_preview_options" => %{"is_disabled" => message.buttons != []}
      }
      |> put("reply_parameters", place == 0 && answers(message.reply_to))
      |> put("message_thread_id", number(message.thread))
      |> put("ephemeral_message_parameters", only_for(message.only_for))
      |> put("reply_markup", place == last && under(message))
    end
  end

  # Telegram calls whoever an "@name" names, so a sign nobody sees stands in it.
  defp calling(parts, :anyone), do: parts

  defp calling(parts, :nobody) do
    for part <- parts, do: Enum.map(part, &unnamed/1)
  end

  defp unnamed({:link, words, url}), do: {:link, unnamed(words), url}
  defp unnamed({kind, text}), do: {kind, unnamed(text)}
  defp unnamed(text), do: Regex.replace(~r{(?<![\w@/])@(?=\w)}u, text, "@\u2060")

  defp put(payload, _name, nothing) when nothing in [nil, false], do: payload
  defp put(payload, name, value), do: Map.put(payload, name, value)

  defp answers(nil), do: nil

  defp answers(id),
    do: %{"message_id" => number(id), "allow_sending_without_reply" => true}

  defp only_for(nil), do: nil
  defp only_for(person), do: %{"receiver_user_id" => number(person)}

  # In a group Telegram would open the reply for everybody.
  defp under(%{wants_reply: :direct}), do: %{"force_reply" => true}
  defp under(%{buttons: buttons}), do: keyboard(buttons)

  defp keyboard([]), do: nil

  defp keyboard(buttons),
    do: %{"inline_keyboard" => buttons |> Enum.map(&button/1) |> Enum.chunk_every(2)}

  defp button(%{url: url} = button) when is_binary(url),
    do: %{"text" => button.label, "url" => url}

  defp button(button),
    do:
      put(
        %{"text" => button.label, "callback_data" => button.action},
        "style",
        @styles[button.tone]
      )

  defp number(nil), do: nil

  defp number(id) do
    case Integer.parse(id) do
      {number, ""} -> number
      _another_platforms -> nil
    end
  end

  # What Telegram counts: units of UTF-16.
  defp units(text),
    do: text |> :unicode.characters_to_binary(:utf8, {:utf16, :big}) |> byte_size() |> div(2)

  defp html({:plain, text}), do: safe(text)
  defp html({:bold, text}), do: "<b>#{safe(text)}</b>"
  defp html({:italic, text}), do: "<i>#{safe(text)}</i>"
  defp html({:code, text}), do: "<code>#{safe(text)}</code>"
  defp html({:link, words, url}), do: ~s(<a href="#{safe(url)}">#{safe(words)}</a>)

  defp safe(text), do: Plug.HTML.html_escape(text)

  defp words({_kind, text}), do: text
  defp words({:link, words, _url}), do: words

  @impl true
  # One that says nothing only ends the wait of the button, so the message after it goes out however it went.
  def send(%{"method" => "answerCallbackQuery"} = payload, _room, %{secrets: %{token: token}})
      when not is_map_key(payload, "text") do
    Api.call(token, "answerCallbackQuery", Map.delete(payload, "method"))
    {:ok, "answered"}
  end

  def send(%{"method" => method} = payload, room, %{secrets: %{token: token}}) do
    params = Map.delete(payload, "method")
    token |> Api.call(method, to(method, params, room)) |> Api.ended()
  end

  def send(_payload, _room, _no_token),
    do: Api.ended({:refused, %{code: 401, said: "", more: %{}}})

  defp to("answerCallbackQuery", params, _room), do: params
  defp to(_message, params, room), do: Map.put(params, "chat_id", number(room))

  @impl true
  def edit(payload, room, message_id, %{secrets: %{token: token}}) do
    params =
      payload
      |> Map.take(["text", "parse_mode", "link_preview_options", "reply_markup"])
      |> Map.merge(%{"chat_id" => number(room), "message_id" => number(message_id)})

    case Api.call(token, "editMessageText", params) do
      # The message says that already.
      {:refused, %{said: "Bad Request: message is not modified" <> _more}} -> {:ok, message_id}
      answer -> Api.ended(answer)
    end
  end

  @impl true
  def link_hint(code, %{name: "@" <> name}),
    do: %{
      text: gettext("Open the bot and press Start. Your account is linked then."),
      url: "https://t.me/#{name}?start=#{code}"
    }

  def link_hint(code, _unnamed),
    do: %{
      text: gettext("Write /start {$code} to the bot in a private chat.", code: code),
      url: nil
    }
end
