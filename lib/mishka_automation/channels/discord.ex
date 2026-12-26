# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord do
  @moduledoc """
  Discord, by an application of the site's own (#50): a person makes the application in Discord's
  Developer Portal, gives it the address of this site, and invites its bot to a server. It is a platform
  like any other (`MishkaAutomation.Channels.Platform`), added by its hook, and a plugin of its own that a
  site may switch off (`plugin/0`), with one step type, `MishkaAutomation.Channels.Discord.SendStep`.

    * Discord calls the account's one address with commands and button presses. Each request is signed
      with the key of the application over the time and the raw body, and one that is more than five
      minutes old is refused.
    * It hears `/ask`, `/link`, `/cards`, `/person`, `/forget`, "Give to the team" on a message, and a button
      (`MishkaAutomation.Channels.Discord.Commands`). Discord sends nothing else over HTTP. A mention of the
      bot, an answer to it and a direct message come over a kept connection
      (`MishkaAutomation.Channels.Discord.Gateway`, `MishkaAutomation.Channels.Discord.Written`).
      What else a channel says never comes here.
    * Discord shows a person at once that their command arrived
      (`MishkaAutomation.Channels.Discord.Interaction`). The answer is a message of the bot, whenever it
      comes, and one to a given message stands under it.
    * What one person alone should read goes through the token of what they did, for a quarter of an hour.
      Without one it is an ordinary message: a bot has no other way to show a message to one person.
    * It tells the roles of whoever writes in a server, so a rule may go by one (`roles/1`,
      `MishkaAutomation.Channels.Rules`).
    * No message calls anybody, whatever name stands in its text.

  Written against version 10 of the HTTP API in December 2026; no answer of the real service is recorded
  yet.
  """

  use MishkaAutomation.Channels.Platform,
    key: "discord",
    label: "Discord",
    summary: "People ask your bot on a Discord server with a command, and it answers there.",
    plugin: "mishka_automation_discord",
    settings: MishkaAutomation.Channels.Discord.Settings,
    secrets: [:token],
    listens: [:webhook, :socket],
    hears: [:direct, :mention, :reply, :command, :press],
    text_limit: 2_000,
    button_limit: 25,
    forms?: true,
    room_gap_ms: 1_000,
    edits?: true,
    private?: true

  use Gettext, backend: MishkaCmsCore.Gettext

  import Bitwise

  alias MishkaAutomation.Channels.Discord.{Api, Commands, Gateway, Interaction, Words, Written}
  alias MishkaAutomation.Channels.Discord.Gateway.Wire
  alias MishkaAutomation.Channels.{Marks, Proof}
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomation.Channels.Practice.Discord, as: StandIn

  @plugin "mishka_automation_discord"
  @json "application/json"

  @text 1_990
  @longest_url 512
  @in_a_row 5
  @styles %{plain: 2, yes: 3, no: 4}
  @only_theirs 64
  @no_previews 4
  # Discord forgets the token of an interaction after a quarter of an hour, and knows it a moment after the
  # door answered.
  @known_after_s 30
  @cannot_answer 160_002

  # What an application may ask to see: who is there, who is online, and every message.
  @intents bsl(1, 12) + bsl(1, 13) + bsl(1, 14) + bsl(1, 15) + bsl(1, 18) + bsl(1, 19)

  @doc ~s(The id of the plugin a site switches: `"mishka_automation_discord"`.)
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  ## Connecting

  @impl true
  def guide(account) do
    Guide.builder(%{
      arrive: gettext("Commands arrive over HTTPS"),
      paste: gettext("the application id, the public key and the bot token"),
      time: gettext("about 5 minutes"),
      lead:
        gettext(
          "You make an application of your own at Discord. It needs no listing and no review."
        ),
      proof:
        gettext(
          "Discord signs every request with the key of the application. We check it first. Discord also sends wrong signatures on purpose, and removes an address that lets one through."
        ),
      header: "X-Signature-Ed25519: ed25519(<time><body>)",
      limits: [
        gettext("{$count} characters a message", count: 2_000),
        gettext("Discord is answered within 3 seconds, and the rest follows"),
        gettext("a message to one person alone only as an answer to what they did")
      ],
      ways: [commands(), mentions()],
      steps: steps(account)
    })
  end

  defp commands do
    %{
      key: "commands",
      title: gettext("Commands and buttons"),
      text: gettext("People ask with /ask, in a channel or in the direct chat with the bot."),
      open: gettext("no connection kept open"),
      footer: gettext("Nothing keeps a connection open. Discord calls this site."),
      hears: [
        %{text: gettext("/ask and /link"), answer: :yes},
        %{text: gettext("/cards, /person and /forget"), answer: :yes},
        %{text: gettext("\"Give to the team\" on a message"), answer: :yes},
        %{text: gettext("Button presses on its cards"), answer: :yes},
        %{text: gettext("A mention or a direct message"), answer: :no},
        %{text: gettext("Every message of a channel"), answer: :never}
      ]
    }
  end

  defp mentions do
    %{
      key: "mentions",
      listens: :socket,
      title: gettext("Also mentions and direct messages"),
      text:
        gettext("People also write the bot's name in a channel, answer it, or write to it alone."),
      open: gettext("one connection kept open"),
      footer:
        gettext(
          "This site keeps one connection to Discord open. Commands and buttons go on beside it."
        ),
      hears: [
        %{text: gettext("Every command and button"), answer: :yes},
        %{text: gettext("A mention in a channel it can see"), answer: :yes},
        %{text: gettext("An answer to one of its messages"), answer: :yes},
        %{text: gettext("Direct messages"), answer: :yes},
        %{text: gettext("Every message of a channel"), answer: :never}
      ]
    }
  end

  defp steps(account) do
    [
      %{
        kind: :ack,
        title: gettext("Make an application"),
        text:
          gettext(
            "Open the Developer Portal of Discord and choose New Application. Its bot comes with it. Leave the three privileged intents off."
          ),
        button: gettext("I made the application"),
        link: %{
          text: gettext("Open the Developer Portal"),
          to: "https://discord.com/developers/applications"
        }
      },
      %{
        kind: :fields,
        title: gettext("Paste the three values"),
        text:
          gettext(
            "The application id and the public key are under General Information, the token under Bot. The token is sealed when you save it and never shown again."
          ),
        busy: gettext("Asking Discord who this token belongs to…"),
        fields: [
          %{
            key: "application",
            label: gettext("Application id"),
            placeholder: "1203948576102938475"
          },
          %{key: "public_key", label: gettext("Public key"), placeholder: "3f9a0c71d2…"},
          %{key: "token", label: gettext("Bot token"), placeholder: "MTIwMzk0…"}
        ]
      },
      tested(account),
      %{
        kind: :ack,
        title: gettext("Invite the bot to your server"),
        text:
          gettext(
            "Open this link as somebody who may manage the server. It asks to see channels and to send messages, in threads too, and for nothing else."
          ),
        code_title: gettext("The invite link"),
        code: invite(account.settings),
        button: gettext("I invited it")
      },
      %{
        kind: :rooms,
        title: gettext("Try /ask"),
        text:
          gettext(
            "Write /ask in a channel. /link and \"Give to the team\" are there too. If you do not see them, load Discord again. A channel appears here with its first command."
          ),
        button: gettext("Finish")
      }
    ]
  end

  defp tested(account) do
    %{
      kind: :wait,
      waits_for: :handshake,
      title: gettext("Paste our address in the portal"),
      text:
        gettext(
          "Paste it as Interactions Endpoint URL under General Information, and save. Discord tests it at once."
        ),
      code_title: gettext("The address"),
      code: account.address,
      waiting: gettext("Waiting for the test of Discord"),
      got:
        gettext(
          "Discord tested the address. We answered the real request, and refuse one with a wrong signature."
        ),
      help: [
        gettext(
          "This site has to be open to the internet over https, or Discord cannot call it."
        ),
        gettext(
          "The public key has to be the one of this application. With another one every request is refused, and Discord does not save the address."
        )
      ]
    }
  end

  defp invite(%{application: id}) when is_binary(id) do
    query = [
      client_id: id,
      scope: "bot applications.commands",
      permissions: Interaction.permissions()
    ]

    "https://discord.com/oauth2/authorize?" <> URI.encode_query(query)
  end

  defp invite(_not_known), do: nil

  @impl true
  def check(%{settings: settings, secrets: %{token: token}}) do
    case Api.call(token, :get, "application", "/applications/@me") do
      {:ok, %{"id" => _id, "name" => _name} = application} ->
        belongs(application, settings)

      {:refused, 401, _code} ->
        {:error,
         gettext(
           "Discord does not know this bot token. Copy it again from the page Bot, or make a new one there."
         )}

      {:refused, _status, code} ->
        {:error,
         gettext("Discord refused the token, with its number {$code}.", code: to_string(code))}

      _unanswered ->
        {:error, gettext("Discord did not answer. Nothing was saved. Try again in a minute.")}
    end
  end

  defp belongs(%{"id" => id, "name" => name}, %{application: another}) when id != another,
    do:
      {:error,
       gettext(
         "This token belongs to another application, {$name}. Copy the three values from one application.",
         name: name
       )}

  defp belongs(%{"verify_key" => key, "name" => name}, %{public_key: another})
       when is_binary(key) and key != another,
       do:
         {:error,
          gettext("This is not the public key of the application {$name}. Copy it again.",
            name: name
          )}

  defp belongs(%{"id" => id, "name" => name} = application, _settings),
    do:
      {:ok,
       %{
         external_id: id,
         name: String.slice(name, 0, 200),
         found: [
           gettext("It is the application {$name}", name: name),
           intents(application["flags"])
         ]
       }}

  defp intents(flags) when is_integer(flags) and band(flags, @intents) != 0,
    do:
      gettext(
        "It has a privileged intent it does not need. Turn the three off on the page Bot of the application."
      )

  defp intents(_none), do: gettext("The bot asks for no privileged intent")

  # The commands are the application's, so they are there before the bot is in any server.
  @impl true
  def setup(%{settings: settings, secrets: %{token: token}}) do
    case tell(settings, token, Commands.all()) do
      {:ok, _commands} ->
        {:ok,
         [
           gettext(
             "Discord knows its commands: /{$ask}, /{$link}, /{$cards}, /{$person}, /{$forget} and \"{$give}\"",
             ask: Commands.ask(),
             link: Commands.link(),
             cards: Commands.cards(),
             person: Commands.person(),
             forget: Commands.forget(),
             give: Commands.give()
           )
         ]}

      {:refused, _status, code} ->
        {:error,
         gettext("Discord refused the commands, with its number {$code}.", code: to_string(code))}

      _unanswered ->
        {:error, gettext("Discord did not take the commands. Try again in a minute.")}
    end
  end

  @impl true
  def teardown(%{settings: %{application: id} = settings, secrets: %{token: token}})
      when is_binary(id) do
    case tell(settings, token, []) do
      {:ok, _none} -> :ok
      _not_told -> {:error, gettext("Discord still shows the commands of the application.")}
    end
  end

  def teardown(_never_connected), do: :ok

  defp tell(%{application: id}, token, commands),
    do: Api.call(token, :put, "commands", "/applications/#{id}/commands", commands)

  ## Hearing

  # Mentions and direct messages; an application of the practice chat is told them by it.
  @impl true
  def listen(%{secrets: secrets}, link) do
    wire = if StandIn.stand_in(secrets[:token] || ""), do: StandIn.Gateway, else: Wire.Mint
    {Gateway, Keyword.put(link, :wire, wire)}
  end

  @impl true
  def verify(request, %{settings: settings, secrets: %{token: token}}) when is_binary(token) do
    time = request.headers["x-signature-timestamp"]

    with :ok <- Proof.fresh(time, request.at) do
      Proof.ed25519(
        request.headers["x-signature-ed25519"],
        settings && settings.public_key,
        [time, request.body]
      )
    end
  end

  def verify(_request, _no_token), do: {:error, :wrong}

  @impl true
  def handshake(request, _account) do
    case Interaction.read(request.body) do
      {:ok, %{"type" => 1}} -> {:reply, 200, @json, ~s({"type":1})}
      _an_interaction -> :none
    end
  end

  # Discord proves every request in its headers. What came over the kept connection has none.
  @impl true
  def heard(%{headers: none} = request, account) when none == %{} do
    case Written.heard(request.body, account, request.at) do
      {:ok, heard} -> {:ok, heard}
      {:error, _why} -> {:error, "Discord told a message that could not be read or placed."}
    end
  end

  def heard(request, account) do
    with {:ok, interaction} <- Interaction.read(request.body),
         {:ok, heard} <- Interaction.heard(interaction, account, request.at) do
      {:ok, heard}
    else
      {:error, _why} -> {:error, "Discord sent something that is not one of its interactions."}
    end
  end

  @impl true
  def answer(request, account) do
    {:ok, interaction} = Interaction.read(request.body)
    {:reply, 200, @json, interaction |> Interaction.answer(account) |> JSON.encode!()}
  end

  # Discord names a person with everything they do, and a channel too, but not the channel of a thread.
  @impl true
  def named({:room, id}, %{secrets: %{token: token}}) do
    case Api.call(token, :get, "channel", "/channels/" <> id) do
      {:ok, %{"name" => name}} when is_binary(name) and name != "" -> {:ok, "#" <> name}
      _unknown -> :unknown
    end
  end

  def named(_what, _account), do: :unknown

  @impl true
  def roles(%{secrets: %{token: token}}) do
    with {:ok, servers} when is_list(servers) <-
           Api.call(token, :get, "servers", "/users/@me/guilds"),
         {:ok, roles} <- of_servers(servers, token) do
      {:ok, Enum.sort_by(roles, &String.downcase(&1.name))}
    else
      {:refused, 401, _code} ->
        {:error, gettext("Discord does not know this bot token any more.")}

      {:refused, _status, code} ->
        {:error,
         gettext("Discord did not tell its roles, with its number {$code}.",
           code: to_string(code)
         )}

      _unanswered ->
        {:error, gettext("Discord could not be asked for its roles. Try again in a minute.")}
    end
  end

  # A bot that is in one server alone needs no name of it beside the role.
  defp of_servers(servers, token) do
    several? = match?([_one, _another | _more], servers)

    Enum.reduce_while(servers, {:ok, []}, fn server, {:ok, before} ->
      case of_server(server, several?, token) do
        {:ok, here} -> {:cont, {:ok, before ++ here}}
        another -> {:halt, another}
      end
    end)
  end

  defp of_server(%{"id" => id} = server, several?, token) do
    case Api.call(token, :get, "roles", "/guilds/#{id}/roles") do
      {:ok, roles} when is_list(roles) ->
        {:ok, for(role <- roles, given?(role, id), do: role(role, several? && server["name"]))}

      another ->
        another
    end
  end

  # Everybody has the role that is called as its server, and a bot has one of its own.
  defp given?(%{"id" => id, "name" => name} = role, server) when is_binary(name),
    do: id != server and not is_map_key(role["tags"] || %{}, "bot_id")

  defp given?(_nameless, _server), do: false

  defp role(%{"id" => id, "name" => name}, server) when is_binary(server),
    do: %{id: id, name: String.slice("#{name} (#{server})", 0, 200)}

  defp role(%{"id" => id, "name" => name}, _alone),
    do: %{id: id, name: String.slice(name, 0, 200)}

  ## Writing

  @impl true
  def render(message, _account) do
    {buttons, text} = opened(message)
    parts = Marks.parts(text, @text, &Words.size/1, &Words.beside/1)
    last = length(parts) - 1

    for {part, place} <- Enum.with_index(parts) do
      %{
        "content" => Enum.map_join(part, &Words.mark/1),
        "allowed_mentions" => %{"parse" => []},
        "flags" => if(buttons == [], do: 0, else: @no_previews)
      }
      |> put("message_reference", place == 0 && answers(message.reply_to))
      |> put("components", place == last && rows(buttons))
      |> put("thread", message.thread)
      |> put("handle", message.only_for && to_one(message.handle, place))
    end
  end

  # The first part takes the place that waits for an answer, and the next ones come after it.
  defp to_one("first:" <> rest, place) when place > 0, do: "more:" <> rest
  defp to_one(handle, _place), do: handle

  # An address too long for a button of Discord is a link in the text.
  defp opened(%{buttons: buttons, text: text}) do
    {long, buttons} = Enum.split_with(buttons, &(&1.url && String.length(&1.url) > @longest_url))
    {buttons, Enum.join([text | Enum.map(long, &"[#{&1.label}](#{&1.url})")], "\n")}
  end

  defp put(payload, _name, nothing) when nothing in [nil, false, []], do: payload
  defp put(payload, name, value), do: Map.put(payload, name, value)

  defp answers(nil), do: nil
  defp answers(id), do: %{"message_id" => id, "fail_if_not_exists" => false}

  defp rows(buttons) do
    for row <- Enum.chunk_every(buttons, @in_a_row),
        do: %{"type" => 1, "components" => Enum.map(row, &button/1)}
  end

  defp button(%{url: url} = button) when is_binary(url),
    do: %{"type" => 2, "style" => 5, "label" => button.label, "url" => url}

  defp button(button),
    do: %{
      "type" => 2,
      "style" => Map.fetch!(@styles, button.tone),
      "label" => button.label,
      "custom_id" => Interaction.named(button)
    }

  @impl true
  def send(payload, room, %{secrets: %{token: token}} = account) do
    {way, params} = Map.split(payload, ["thread", "handle"])

    case Interaction.handle(way["handle"]) do
      nil -> post(token, way["thread"] || room, params)
      handle -> alone(token, account.settings, handle, params)
    end
  end

  def send(_payload, _room, _no_token), do: Api.ended({:refused, 401, 0})

  defp post(token, channel, params) do
    case Api.call(token, :post, "message", "/channels/#{channel}/messages", params) do
      # It may write and not read here, and only who reads may answer a message.
      {:refused, _status, @cannot_answer} when is_map_key(params, "message_reference") ->
        post(token, channel, Map.delete(params, "message_reference"))

      answer ->
        Api.ended(answer)
    end
  end

  # What is shown to one person alone, by the token of what they did.
  defp alone(token, %{application: id}, {where, at, interaction}, params) do
    params = Map.delete(params, "message_reference")
    path = "/webhooks/#{id}/#{interaction}"

    answered =
      case where do
        :first ->
          Api.answer(token, :patch, "answer", path <> "/messages/@original", params)

        :more ->
          Api.answer(
            token,
            :post,
            "answer",
            path,
            Map.update!(params, "flags", &(&1 + @only_theirs))
          )
      end

    case answered do
      {:refused, 404, _code} -> unknown(DateTime.to_unix(DateTime.utc_now()) - at)
      {:refused, 401, _code} -> too_late()
      answer -> Api.ended(answer)
    end
  end

  defp unknown(seconds) when seconds < @known_after_s, do: {:wait, 1}
  defp unknown(_seconds), do: too_late()

  defp too_late,
    do:
      {:refused,
       gettext("Discord lets a command be answered to one person alone for 15 minutes only.")}

  # A message whose buttons go is sent none, and Discord takes its old ones away.
  @impl true
  def edit(payload, room, message_id, %{secrets: %{token: token}}) do
    params = %{
      "content" => payload["content"],
      "allowed_mentions" => payload["allowed_mentions"],
      "components" => payload["components"] || []
    }

    path = "/channels/#{payload["thread"] || room}/messages/#{message_id}"
    token |> Api.call(:patch, "message", path, params) |> Api.ended()
  end

  def edit(_payload, _room, _message_id, _no_token), do: Api.ended({:refused, 401, 0})

  @impl true
  def link_hint(code, account),
    do: %{
      text:
        gettext(
          "Write /link {$code} on the server, or in the direct chat with {$name}. Only you see the answer.",
          code: code,
          name: account.name || "Mishka"
        ),
      url: nil
    }
end
