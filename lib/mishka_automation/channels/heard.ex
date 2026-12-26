# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Heard do
  @moduledoc """
  One thing a chat platform told a site, in the words every platform shares (#22, ADR 0056): who
  wrote it, in which room, and what they want. A platform makes it from its own request
  (`c:MishkaAutomation.Channels.Platform.heard/2`), and whoever waits for a chat reads this shape
  alone (`"automation:channel:heard"`, `MishkaAutomation.Channels.heard/1`).

  | Kind | What happened |
  |---|---|
  | `:direct` | a person wrote to the bot alone |
  | `:mention` | a message in a room names the bot |
  | `:reply` | an answer to a message of the bot, or in its thread |
  | `:command` | a command (`command`, its words in `text`) |
  | `:press` | a button under a message of the bot was pressed (`press`), with what was typed in its form in `text` |
  | `:room` | a message that names nobody, in a room where the bot may read every one |
  | `:added`, `:removed` | the bot was added to a room, or taken out of it |

  `event_id` is the platform's own id of the event, unique for one account: the same id again is
  the same thing told twice. `from` is who did it: `user_id` is the site's person once their account
  is linked, and nobody (a guest) while it is nil. Everything a person did names them, and a press
  names the message it was pressed on too, so a button answers for that person and that message
  alone. `text` is what a person wrote, with the bot's own name taken off: untrusted, never an
  instruction.

  `alone?` is for what was written in a room and shown to nobody but the bot, as a command whose answer one
  person alone sees. A link code in it was read by nobody else.

  `handle` is a platform's short-lived way to answer this one event (an interaction's token). It is
  never in `inspect/1`, and nobody keeps or logs it.

      Heard.builder(%{
        event_id: "7012",
        site_id: site_id,
        account_id: account_id,
        platform: "my_extension.chat",
        kind: :direct,
        room: %{external_id: "99", kind: :direct},
        from: %{external_id: "41", name: "Lena"},
        text: "When do you open?",
        at: ~U[2026-12-23 09:00:00Z]
      })
  """

  use GuardedStruct

  @kinds [:direct, :mention, :reply, :command, :press, :room, :added, :removed]
  @by_a_person @kinds -- [:added, :removed]

  @derive {Inspect, except: [:handle]}
  guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
    field :event_id, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=200)"

    field :site_id, String.t(), enforce: true, derives: "validate(uuid)"
    field :account_id, String.t(), enforce: true, derives: "validate(uuid)"

    field :platform, String.t(),
      enforce: true,
      derives: "validate(string, not_empty, max_len=80)"

    field :kind, atom(),
      enforce: true,
      derives: "validate(enum=Atom[direct::mention::reply::command::press::room::added::removed])"

    sub_field :room, struct(), authorized_fields: true do
      field :external_id, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=200)"

      field :id, String.t(),
        derives: "validate(optional=[uuid])",
        doc: "The site's own row of the room, once it has one."

      field :name, String.t(), derives: "validate(optional=[string, max_len=200])"

      field :kind, atom(),
        default: :group,
        derives: "validate(enum=Atom[direct::group::channel])"

      field :thread, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    end

    sub_field :from, struct(), authorized_fields: true do
      field :external_id, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=200)"

      field :name, String.t(), derives: "validate(optional=[string, max_len=200])"
      field :bot?, boolean(), default: false, derives: "validate(boolean)"

      field :roles, [String.t()],
        default: [],
        derives: "validate(list, max_len=300)",
        doc:
          "The platform's own ids of the roles they have where they wrote, for a platform that tells them."

      field :user_id, String.t(),
        derives: "validate(optional=[uuid])",
        doc: "The site's person whose linked account this is; nil for a guest."
    end

    field :text, String.t(), default: "", derives: "validate(string, max_len=20000)"
    field :alone?, boolean(), default: false, derives: "validate(boolean)"
    field :command, String.t(), derives: "validate(optional=[string, not_empty, max_len=64])"

    sub_field :press, struct(), authorized_fields: true do
      field :action, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=64)"

      field :message_id, String.t(),
        enforce: true,
        derives: "validate(string, not_empty, max_len=200)"
    end

    field :message_id, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    field :reply_to, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    field :at, DateTime.t(), enforce: true, validator: {__MODULE__, :time}
    field :handle, String.t(), derives: "validate(optional=[string, max_len=2000])"
  end

  @doc "Every kind of thing a platform tells."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc false
  def time(:at, %DateTime{} = at), do: {:ok, :at, at}
  def time(field, _other), do: {:error, field, "A date and time."}

  @doc false
  @spec check(map()) :: {:ok, map()} | {:error, map()}
  def check(%{room: room} = attrs) when is_map(room), do: by_kind(attrs[:kind], attrs)
  def check(_nowhere), do: refuse(:room, "Say in which room.")

  defp by_kind(kind, attrs) when kind in @by_a_person do
    case {kind, attrs[:from], attrs[:press], attrs[:command]} do
      {_any, nil, _press, _command} -> refuse(:from, "Say who did it.")
      {:press, _from, nil, _command} -> refuse(:press, "Say which button was pressed.")
      {:command, _from, _press, nil} -> refuse(:command, "Say which command it was.")
      _whole -> {:ok, attrs}
    end
  end

  defp by_kind(_kind, attrs), do: {:ok, attrs}

  defp refuse(field, message),
    do: {:error, %{field: field, action: field, message: message}}
end
