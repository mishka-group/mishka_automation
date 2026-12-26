# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Slack do
  @moduledoc """
  Slack, by an app of the site's own (#49): a person makes the app from a manifest this site writes,
  installs it to their workspace, and invites its bot to a channel. It is a platform like any other
  (`MishkaAutomation.Channels.Platform`), added by its hook, and a plugin of its own that a site may
  switch off (`plugin/0`), with one step type, `MishkaAutomation.Channels.Slack.SendStep`.

    * Slack calls the account's one address with events and with button presses. Each request is
      signed with the app's signing secret over the time and the raw body, and one that is more than
      five minutes old is refused.
    * It hears what is meant for it: a mention in a channel it was invited to, a direct message and a
      button. The manifest asks for no scope that reads what a channel says, so nothing else is ever
      sent here. Two scopes give the name of a room and say that the bot was added to it.
    * The answer to a mention goes in the thread of the message that asked.
    * A text goes as Slack's mrkdwn (`MishkaAutomation.Channels.Marks`). A message with buttons is
      blocks, of at most 3,000 characters each.
    * What one person alone should read is an ephemeral message, which Slack shows only to somebody who
      is there. In a direct message it is an ordinary one.

  Written against the documentation of the Events API, the Web API and Block Kit in December 2026; no
  answer of the real service is recorded yet.
  """

  use MishkaAutomation.Channels.Platform,
    key: "slack",
    label: "Slack",
    summary:
      "People mention your bot in a Slack channel or write to it, and it answers in the thread.",
    plugin: "mishka_automation_slack",
    settings: MishkaAutomation.Channels.Slack.Settings,
    secrets: [:token, :signing],
    listens: [:webhook],
    hears: [:direct, :mention, :command, :press, :added, :removed],
    text_limit: 4_000,
    button_limit: 20,
    room_gap_ms: 1_000,
    edits?: true,
    private?: true,
    slash?: false

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.{Marks, Proof}
  alias MishkaAutomation.Channels.Platform.Guide
  alias MishkaAutomation.Channels.Slack.{Api, Event}

  @plugin "mishka_automation_slack"
  @scopes ~w(app_mentions:read channels:read chat:write groups:read im:history users:read)
  @events ~w(app_mention channel_left group_left member_joined_channel message.im)
  # With one of these the app reads every message of a room.
  @reads_rooms ~w(channels:history groups:history mpim:history)

  # What a text and a block hold, less some room for the marks of the words.
  @text 3_900
  @with_buttons 2_500
  @block 3_000
  @longest_url 2_000
  @styles %{yes: "primary", no: "danger"}

  @doc ~s(The id of the plugin a site switches: `"mishka_automation_slack"`.)
  @spec plugin() :: String.t()
  def plugin, do: @plugin

  ## Connecting

  @impl true
  def guide(account) do
    Guide.builder(%{
      arrive: gettext("Messages arrive by the Events API"),
      paste: gettext("the bot token and the signing secret"),
      time: gettext("about 5 minutes"),
      lead:
        gettext(
          "You make an app in your own workspace from our manifest. It needs no listing and no review."
        ),
      proof:
        gettext(
          "Slack signs every request with the signing secret. We check the signature, and refuse a request older than 5 minutes."
        ),
      header: ~s|X-Slack-Signature: v0=hmac_sha256("v0:<time>:<body>")|,
      limits: [
        gettext("{$count} characters a message", count: 4_000),
        gettext("about 1 message a second in a channel"),
        gettext("an answer lands in the thread that asked")
      ],
      ways: [meant()],
      steps: steps(account)
    })
  end

  defp meant do
    %{
      key: "meant",
      title: gettext("Only what is meant for it"),
      text: gettext("A mention in a channel it was invited to, and direct messages."),
      open: gettext("no connection kept open"),
      footer: gettext("Nothing keeps a connection open. Slack calls this site."),
      hears: [
        %{text: gettext("A mention in a channel it was invited to"), answer: :yes},
        %{text: gettext("Direct messages"), answer: :yes},
        %{text: gettext("Button presses on its cards"), answer: :yes},
        %{text: gettext("Every message of a channel"), answer: :never},
        %{text: gettext("A channel it was not invited to"), answer: :never}
      ]
    }
  end

  defp steps(account) do
    [
      %{
        kind: :ack,
        title: gettext("Create the app from our manifest"),
        text:
          gettext(
            "In Slack choose to create an app from a manifest, pick your workspace, and paste this. The address of this site is already in it. You may change the name."
          ),
        code_title: gettext("The manifest"),
        code: account.address && manifest(account.address),
        button: gettext("I created the app"),
        link: %{
          text: gettext("Open your apps in Slack"),
          to: "https://api.slack.com/apps?new_app=1"
        }
      },
      %{
        kind: :ack,
        title: gettext("Install it to your workspace"),
        text:
          gettext(
            "Open Install App in the settings of your app. Slack shows what the app may do. It cannot read what your channels say."
          ),
        button: gettext("I installed it")
      },
      %{
        kind: :fields,
        title: gettext("Paste the bot token and the signing secret"),
        text:
          gettext(
            "The token is under Install App, the signing secret under Basic Information. Both are sealed when you save them and never shown again."
          ),
        busy: gettext("Asking Slack who this token belongs to…"),
        fields: [
          %{key: "token", label: gettext("Bot token"), placeholder: "xoxb-…"},
          %{key: "signing", label: gettext("Signing secret"), placeholder: "8f742231b10e…"}
        ]
      },
      tested(account),
      %{
        kind: :rooms,
        title: gettext("Invite it to a channel"),
        text:
          gettext(
            "Write /invite {$name} in a channel. It answers a mention there, and a direct message anywhere.",
            name: called(account.name)
          ),
        button: gettext("Finish")
      }
    ]
  end

  defp tested(account) do
    %{
      kind: :wait,
      waits_for: :handshake,
      title: gettext("Slack checks our address"),
      text:
        gettext(
          "Open App Manifest in the settings of your app. Slack says there that the address is not verified yet: press the link that verifies it. Slack then sends one test request."
        ),
      code_title: gettext("The address"),
      code: account.address,
      waiting: gettext("Waiting for the test request of Slack"),
      got: gettext("Slack sent its test request and we answered it"),
      help: [
        gettext("This site has to be open to the internet over https, or Slack cannot call it."),
        gettext(
          "The signing secret has to be the one of this app. With another one every request is refused."
        ),
        gettext(
          "Event Subscriptions and Interactivity in the settings of your app hold the same address."
        )
      ]
    }
  end

  @doc "The manifest of the app that calls `address`, as the text a person pastes in Slack."
  @spec manifest(String.t()) :: String.t()
  def manifest(address) do
    %{
      "display_information" => %{
        "name" => "Mishka",
        "description" => gettext("Answers in Slack for your site.")
      },
      "features" => %{
        "app_home" => %{
          "home_tab_enabled" => false,
          "messages_tab_enabled" => true,
          "messages_tab_read_only_enabled" => false
        },
        "bot_user" => %{"display_name" => "Mishka", "always_online" => true}
      },
      "oauth_config" => %{"scopes" => %{"bot" => @scopes}},
      "settings" => %{
        "event_subscriptions" => %{"request_url" => address, "bot_events" => @events},
        "interactivity" => %{"is_enabled" => true, "request_url" => address},
        "org_deploy_enabled" => false,
        "socket_mode_enabled" => false,
        "token_rotation_enabled" => false
      }
    }
    |> :json.format()
    |> IO.iodata_to_binary()
    |> String.trim()
  end

  # An account is named `mishka (My workspace)`: two workspaces may each have a bot of one name.
  defp called(nil), do: "@Mishka"
  defp called(name), do: "@" <> (name |> String.split(" (", parts: 2) |> hd())

  @impl true
  def check(%{secrets: %{token: token}}) do
    with {:ok, %{"user_id" => id, "user" => user} = who, scopes} <- Api.who(token),
         {:ok, said} <- allowed(scopes) do
      team = who["team"] || ""
      it_is = gettext("It is the app {$name} in the workspace {$team}", name: user, team: team)

      {:ok,
       %{
         external_id: id,
         name: String.slice("#{user} (#{team})", 0, 200),
         found: [it_is | said]
       }}
    else
      {:refused, why} ->
        {:error, refused(Api.unknown?(why), why)}

      {:error, sentence} ->
        {:error, sentence}

      _unanswered ->
        {:error, gettext("Slack did not answer. Nothing was saved. Try again in a minute.")}
    end
  end

  defp refused(true, _why),
    do:
      gettext(
        "Slack does not know this bot token. Copy it again from Install App, or install the app once more."
      )

  defp refused(false, why), do: gettext("Slack refused the token: {$why}", why: why)

  # What the app may do beside what it needs. Slack says it with every answer.
  defp allowed([]), do: {:ok, []}

  defp allowed(scopes) do
    case {@scopes -- scopes, Enum.filter(scopes, &(&1 in @reads_rooms)), scopes -- @scopes} do
      {[_one | _more] = missing, _reads, _extra} ->
        {:error,
         gettext(
           "The app may not do all it needs. It lacks: {$scopes}. Put our manifest in App Manifest again and install the app once more.",
           scopes: Enum.join(missing, ", ")
         )}

      {[], [], []} ->
        {:ok,
         [gettext("It has the {$count} scopes it needs and no more", count: length(@scopes))]}

      {[], [], extra} ->
        {:ok,
         [gettext("It has more scopes than it needs: {$scopes}", scopes: Enum.join(extra, ", "))]}

      {[], reads, _extra} ->
        {:ok,
         [
           gettext(
             "It may read every message of a channel: {$scopes}. We never ask for that. Take it out of the app and install it again.",
             scopes: Enum.join(reads, ", ")
           )
         ]}
    end
  end

  # The manifest told Slack the address already.
  @impl true
  def setup(_account), do: {:ok, []}

  ## Hearing

  @impl true
  def verify(request, %{secrets: secrets}) do
    time = request.headers["x-slack-request-timestamp"]

    with :ok <- Proof.fresh(time, request.at) do
      request.headers["x-slack-signature"]
      |> signature()
      |> Proof.hmac(secrets[:signing], ["v0:", time, ":", request.body])
    end
  end

  defp signature("v0=" <> hex), do: hex
  defp signature(_another), do: nil

  @impl true
  def handshake(request, _account) do
    case Event.read(request.body) do
      {:ok, %{"type" => "url_verification", "challenge" => challenge}}
      when is_binary(challenge) ->
        {:reply, 200, "text/plain", String.slice(challenge, 0, 500)}

      _an_event ->
        :none
    end
  end

  @impl true
  def heard(request, account) do
    case Event.heard(request.body, account, request.at) do
      {:ok, heard} -> {:ok, heard}
      {:error, _why} -> {:error, "Slack sent something that is not one of its requests."}
    end
  end

  @impl true
  def named({:person, id}, %{secrets: %{token: token}}) do
    case Api.call(token, "users.info", %{"user" => id}) do
      {:ok, %{"user" => person}} ->
        [person["profile"]["display_name"], person["real_name"], person["name"]]
        |> Enum.find(&(&1 not in [nil, ""]))
        |> known()

      _unknown ->
        :unknown
    end
  end

  def named({:room, id}, %{secrets: %{token: token}}) do
    case Api.call(token, "conversations.info", %{"channel" => id}) do
      {:ok, %{"channel" => %{"name" => name}}} when is_binary(name) and name != "" ->
        {:ok, "#" <> name}

      _unknown ->
        :unknown
    end
  end

  def named(_what, _no_token), do: :unknown

  defp known(nil), do: :unknown
  defp known(name), do: {:ok, name}

  ## Writing

  @impl true
  def render(%{buttons: buttons} = message, _account) do
    limit = if buttons == [], do: @text, else: @with_buttons
    parts = Marks.parts(message.text, limit, &length_of/1)
    last = length(parts) - 1

    for {part, place} <- Enum.with_index(parts) do
      %{
        "method" => "chat.postMessage",
        "text" => Enum.map_join(part, &mark/1),
        "unfurl_links" => buttons == [],
        "unfurl_media" => buttons == []
      }
      |> put("blocks", place == last && blocks(part, buttons))
      |> to_whom(message)
    end
  end

  defp put(payload, _name, nothing) when nothing in [nil, false], do: payload
  defp put(payload, name, value), do: Map.put(payload, name, value)

  # Slack has no answer but a thread, and what was heard in a channel always names its own.
  # Who is asked for words is asked under the message it is about, where the answer names that thread.
  defp to_whom(payload, %{only_for: nil, wants_reply: wants} = message) when not is_nil(wants),
    do: put(payload, "thread_ts", message.thread || message.reply_to)

  defp to_whom(payload, %{only_for: nil} = message), do: put(payload, "thread_ts", message.thread)

  # Slack hides an ephemeral message in a thread nobody has answered in yet.
  defp to_whom(payload, %{only_for: person, thread: thread, reply_to: asked}) do
    payload
    |> Map.drop(["unfurl_links", "unfurl_media"])
    |> Map.merge(%{"method" => "chat.postEphemeral", "user" => person})
    |> put("thread_ts", thread != asked && thread)
  end

  defp length_of(text), do: text |> safe() |> String.length()

  defp blocks(_part, []), do: nil

  # Slack looks for names in the text of a block on its own (`@channel`), but not in a `verbatim` one.
  defp blocks(part, buttons) do
    texts =
      for text <- sections(part) do
        words = %{"type" => "mrkdwn", "text" => text, "verbatim" => true}
        %{"type" => "section", "text" => words}
      end

    texts ++ [%{"type" => "actions", "elements" => Enum.with_index(buttons, &button/2)}]
  end

  defp sections(part) do
    part
    |> Enum.map(&mark/1)
    |> Enum.chunk_while("", &fill/2, &{:cont, &1, ""})
    |> Enum.reject(&(String.trim(&1) == ""))
  end

  defp fill(text, block) do
    case String.length(block) + String.length(text) <= @block do
      true -> {:cont, block <> text}
      false -> {:cont, block, text}
    end
  end

  defp button(button, place) do
    %{
      "type" => "button",
      "action_id" => "b#{place}",
      "text" => %{"type" => "plain_text", "text" => button.label}
    }
    |> put("url", button.url)
    |> put("value", button.action)
    |> put("style", @styles[button.tone])
  end

  defp mark({:plain, text}), do: safe(text)
  defp mark({:bold, text}), do: "*#{safe(text)}*"
  defp mark({:italic, text}), do: "_#{safe(text)}_"
  defp mark({:code, text}), do: "`#{safe(text)}`"

  defp mark({:link, words, url}) when byte_size(url) <= @longest_url,
    do: "<#{address(url)}|#{safe(words)}>"

  defp mark({:link, words, _too_long}), do: safe(words)

  # The three characters Slack reads itself, so no text calls everybody of a channel.
  defp safe(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
  end

  defp address(url) do
    url
    |> String.replace("&", "&amp;")
    |> String.replace("<", "%3C")
    |> String.replace(">", "%3E")
    |> String.replace("|", "%7C")
  end

  @impl true
  def send(%{"method" => method} = payload, room, %{secrets: %{token: token}}) do
    {method, params} = alone(method, Map.delete(payload, "method"), room)
    token |> Api.call(method, Map.put(params, "channel", room)) |> Api.ended()
  end

  def send(_payload, _room, _no_token), do: Api.ended({:refused, "not_authed"})

  # A direct message is read by one person anyway, and an ephemeral one there would not stay.
  defp alone("chat.postEphemeral", params, "D" <> _direct),
    do: {"chat.postMessage", Map.delete(params, "user")}

  defp alone(method, params, _room), do: {method, params}

  # A message whose buttons go is sent no blocks, and Slack takes its old ones away.
  @impl true
  def edit(payload, room, message_id, %{secrets: %{token: token}}) do
    params = %{
      "channel" => room,
      "ts" => message_id,
      "text" => payload["text"],
      "blocks" => payload["blocks"] || []
    }

    token |> Api.call("chat.update", params) |> Api.ended()
  end

  def edit(_payload, _room, _message_id, _no_token), do: Api.ended({:refused, "not_authed"})

  @impl true
  def link_hint(code, account) do
    text =
      gettext("Send this code to {$name} in a direct message: {$code}",
        name: called(account.name),
        code: code
      )

    %{text: text, url: nil}
  end
end
