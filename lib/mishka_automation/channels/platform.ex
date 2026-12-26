# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Platform do
  @moduledoc """
  A chat platform: how a site's account on it is checked, heard and written to (#22, #48, ADR 0056).
  A platform is a module behind mishka_installer's event `"automation:channel:platforms"` (the
  `:platforms` kind of `MishkaAutomation.Plugins`). It speaks the platform's own words and nothing
  else: it keeps no row, starts no process, and knows no workflow and no bot. The rows, the door,
  the order of the sends, the tries and the pauses are Automation's, once for every platform.

      defmodule MyExtension.Chat do
        use MishkaAutomation.Channels.Platform,
          key: "my_extension.chat",
          label: "My chat",
          summary: "Rooms and direct messages of My chat.",
          settings: MyExtension.Chat.Settings,
          secrets: [:token],
          listens: [:webhook],
          hears: [:direct, :mention, :press],
          text_limit: 4_000

        @impl true
        def verify(request, %{secrets: %{token: token}}),
          do: Proof.hmac(request.headers["x-signature"], token, request.body)
        …
      end

  | It says | What it is |
  |---|---|
  | `settings`, `secrets` | the guarded struct of what one account needs, and which of its fields are secrets, kept sealed and never shown again |
  | `makes` | the names of the secrets the site makes itself, 32 random bytes each, new every time the account is connected, and sealed as the others |
  | `listens` | how its events arrive: `:webhook` (it calls the site's address), `:poll` (the site asks for them), `:socket` (a kept connection) |
  | `hears` | which kinds of `MishkaAutomation.Channels.Heard` it tells |
  | `text_limit`, `button_limit`, `room_gap_ms` | the most characters and buttons of one message, and the least time between two messages to one room |
  | `edits?`, `private?` | whether a sent message can be changed, and whether one person alone can be shown a message in a room |
  | `forms?` | whether a button that `asks` for words opens a form of the platform's own, whose words come with the press |
  | `slash?` | whether a text that begins with "/" reaches the site; false for a platform that keeps it for itself |

  ## A request is nobody's until it is proven

  `c:verify/2` is asked before anything else is read, and trusts only a header or a signature over
  the raw body, compared in constant time (`MishkaAutomation.Channels.Proof`). It never trusts the address it came from or
  what the body says of itself. An account with no secret refuses every request. Then `c:handshake/2` answers a platform that only
  asks whether anybody is there, and `c:heard/2` tells what happened: an empty list when it is
  nothing for this site. `c:answer/2` is for a platform that shows a person what its request was answered.

  ## An account is connected in steps

  `c:guide/1` says what a person does and reads, as data, and the connect page draws it
  (`MishkaAutomation.Channels.Platform.Guide`). `c:check/1` asks the platform who the typed secrets
  belong to, before anything is saved; `c:setup/1` then tells it where this site listens. Both say
  what they found in whole sentences, which the page keeps beside the step.

  ## A send says how it ended

  | Answer | What Automation does |
  |---|---|
  | `{:ok, message_id}` | keeps the platform's id of the message |
  | `{:wait, seconds}` | sends it again after the time the platform named |
  | `{:refused, sentence}` | never sends it again, and shows why |
  | `{:denied, sentence}` | tries again; three in a row and the account is failing, and nothing is sent until a person turns it on again: the platform does not know its secret any more |
  | `{:down, sentence}` | tries again later: nothing was sent |
  | `{:uncertain, sentence}` | never sends it again by itself: it may have arrived |

  A sentence never holds the secret. A platform is proven with `MishkaAutomation.Test.PlatformCase`.
  """

  use GuardedStruct, fragments: [MishkaAutomation.Fragments.Plugin]

  alias MishkaAutomation.Channels.{Heard, Message}
  alias MishkaAutomation.Channels.Platform.{Account, Guide, Request}

  @typedoc "How a send or an edit ended."
  @type sent ::
          {:ok, String.t()}
          | {:wait, pos_integer()}
          | {:refused, String.t()}
          | {:denied, String.t()}
          | {:down, String.t()}
          | {:uncertain, String.t()}

  @typedoc "Why a request is not believed (`MishkaAutomation.Channels.Proof`)."
  @type refusal :: :unsigned | :wrong | :old

  guardedstruct do
    field :secrets, list(atom()),
      default: [],
      derives: "validate(list, max_len=10)",
      doc: "The fields of `settings` that are secrets."

    field :makes, list(atom()),
      default: [],
      derives: "validate(list, max_len=10)",
      doc: "The names of the secrets the site makes itself, never fields of `settings`."

    field :plugin, String.t(),
      derives: "validate(optional=[string, not_empty, max_len=80])",
      doc:
        "The plugin a site switches off to be without it (`MishkaAutomation.Settings.Installed`); its own package when empty."

    field :listens, list(atom()),
      enforce: true,
      derives: "validate(list, not_empty, each=[enum=Atom[webhook::poll::socket]])",
      doc: "How its events arrive, the one offered first first."

    field :hears, list(atom()),
      enforce: true,
      derives:
        "validate(list, not_empty, each=[enum=Atom[direct::mention::reply::command::press::room::added::removed]])",
      doc: "The kinds of `MishkaAutomation.Channels.Heard` it tells."

    field :text_limit, integer(),
      enforce: true,
      derives: "validate(integer, min_len=1)",
      doc: "The most characters of one message; `render/2` cuts a longer one."

    field :button_limit, integer(),
      default: 0,
      derives: "validate(integer, min_len=0)",
      doc: "The most buttons of one message; 0 when it has none."

    field :room_gap_ms, integer(),
      default: 0,
      derives: "validate(integer, min_len=0)",
      doc: "The least time between two messages to one room, in milliseconds."

    field :edits?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a message that was sent can be changed (`edit/4`)."

    field :private?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc: "Whether a message in a room can be shown to one person alone (`only_for`)."

    field :forms?, boolean(),
      default: false,
      derives: "validate(boolean)",
      doc:
        "Whether a button that `asks` for words (`MishkaAutomation.Channels.Message`) opens a form of the platform's own; the press then comes with them in `text`."

    field :slash?, boolean(),
      default: true,
      derives: "validate(boolean)",
      doc:
        "Whether a text that begins with \"/\" reaches the site. Where it does not, people are told to write a command without it."

    callback :verify,
             [request :: Request.t(), account :: Account.t()],
             :ok | {:error, refusal()},
             doc: "Whether the platform itself sent `request` to this account."

    callback :handshake,
             [request :: Request.t(), account :: Account.t()],
             {:reply, 200..299, String.t(), String.t()} | :none,
             optional: true,
             doc:
               "The status, content type and body that answer a platform which only checks the address; `:none` for a real event. Asked after `verify/2`."

    callback :heard,
             [request :: Request.t(), account :: Account.t()],
             {:ok, [Heard.t()]} | {:error, String.t()},
             doc:
               "What a proven request tells, or nothing when it is not for this site. An event that was asked for or came over a kept connection arrives as a request with its body alone."

    callback :answer,
             [request :: Request.t(), account :: Account.t()],
             {:reply, 200..299, String.t(), String.t()} | :ok,
             optional: true,
             doc:
               "The status, content type and body a proven request is answered with once what it told was kept, for a platform that shows it to the person at once; `:ok` for an empty one. Asks nobody anything."

    callback :listen,
             [account :: Account.t(), link :: keyword()],
             {module(), keyword()} | Supervisor.child_spec(),
             optional: true,
             doc:
               "The child spec of the connection the site keeps for `account`, for a platform with a way that has `listens: :socket`. `link` says whose it is and holds what it needs (`MishkaAutomation.Channels.Sockets`). Opens nothing itself."

    callback :named,
             [what :: {:room | :person, String.t()}, account :: Account.t()],
             {:ok, String.t()} | :unknown,
             optional: true,
             doc:
               "The platform's own name of a room or a person that `heard/2` could tell only by its id. Asked by a job, and seldom twice for one (`MishkaAutomation.Channels.Names`)."

    callback :roles,
             [account :: Account.t()],
             {:ok, [%{id: String.t(), name: String.t()}]} | {:error, String.t()},
             optional: true,
             doc:
               "The roles people have where the account is, by name, for the rule \"A role there\" (`MishkaAutomation.Channels.Rules`). A platform with it tells the roles of whoever wrote with each event (`from.roles` of `MishkaAutomation.Channels.Heard`), so nothing is asked when somebody writes. The error is a sentence for the person who picks."

    callback :guide,
             [account :: Account.t()],
             {:ok, Guide.t()} | {:error, term()},
             doc:
               "What a person does to connect `account`, built with `Guide.builder/1`. Reads nothing and sends nothing; asked too for an account that is not there yet, with no address and no settings."

    callback :check,
             [account :: Account.t()],
             {:ok, %{external_id: String.t(), name: String.t(), found: [String.t()]}}
             | {:error, String.t()},
             doc:
               "Asks the platform who the secrets belong to: its own id and name of the account, and what was found, a sentence each. Changes nothing there."

    callback :setup,
             [account :: Account.t()],
             {:ok, [String.t()]} | {:error, String.t()},
             doc:
               "Tells the platform where to send its events and what it may be asked, and says what was done, a sentence each. Safe to run again."

    callback :teardown,
             [account :: Account.t()],
             :ok | {:error, String.t()},
             optional: true,
             doc: "Tells the platform to send nothing any more, before the account is removed."

    callback :render,
             [message :: Message.t(), account :: Account.t()],
             [map()],
             doc:
               "The platform's own payloads of a message, in order, the buttons on the last one. Reads nothing and sends nothing."

    callback :send,
             [payload :: map(), room :: String.t(), account :: Account.t()],
             sent(),
             doc: "Sends one payload to the room with this id of the platform."

    callback :edit,
             [
               payload :: map(),
               room :: String.t(),
               message_id :: String.t(),
               account :: Account.t()
             ],
             sent(),
             optional: true,
             doc: "Puts `payload` in the place of a message that was sent."

    callback :link_hint,
             [code :: String.t(), account :: Account.t()],
             %{text: String.t(), url: String.t() | nil},
             doc:
               "What a person does in the chat with the code that links their account: a sentence, and an address that opens the right place."
  end
end
