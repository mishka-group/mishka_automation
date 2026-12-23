# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Platform.Guide do
  @moduledoc """
  What a person reads and does to connect an account on a chat platform (#61), as the platform says
  it in `c:MishkaAutomation.Channels.Platform.guide/1`. It is text and an order of steps, so the
  connect page draws every platform the same way and knows none of them.

      Guide.builder(%{
        arrive: gettext("Messages arrive by a webhook"),
        paste: gettext("the bot token"),
        time: gettext("about 3 minutes"),
        …
        ways: [%{key: "meant", listens: :webhook, title: …, hears: [%{text: …, answer: :yes}]}],
        steps: [
          %{kind: :ack, title: …, text: …, button: gettext("I have the token")},
          %{kind: :fields, title: …, text: …, fields: [%{key: "token", label: …}]},
          %{kind: :auto, title: …, text: …, code: account.address, busy: …},
          %{kind: :wait, waits_for: :heard, title: …, text: …, waiting: …},
          %{kind: :rooms, title: …, text: …}
        ]
      })

  | Step | What happens on the page |
  |---|---|
  | `:ack` | the person does something at the platform and says so |
  | `:fields` | they type `fields`, names of the platform's own settings; they are checked with it (`c:MishkaAutomation.Channels.Platform.check/1`) before anything is saved |
  | `:auto` | the site does its part by itself (`c:MishkaAutomation.Channels.Platform.setup/1`), and says so |
  | `:wait` | the page waits for the first event (`:heard`) or for the platform's test of the address (`:handshake`) |
  | `:rooms` | the rooms the account is in appear by themselves |

  A step with `code` shows it in a box with a Copy button, and one with `link` a link to where the
  person does it. `ways` are the ways the account can
  listen, the first the default; a platform with one has no choice to make. `hears` says what the
  bot gets of each: `:yes`, `:no`, `:never`, or `:dropped` for what it reads and does not keep.
  """

  use GuardedStruct

  guardedstruct authorized_fields: true do
    field :arrive, String.t(), enforce: true, derives: "validate(string, not_empty)"
    field :paste, String.t(), enforce: true, derives: "validate(string, not_empty)"
    field :time, String.t(), enforce: true, derives: "validate(string, not_empty)"
    field :lead, String.t(), enforce: true, derives: "validate(string, not_empty)"
    field :proof, String.t(), enforce: true, derives: "validate(string, not_empty)"
    field :header, String.t(), enforce: true, derives: "validate(string, not_empty)"
    field :limits, list(String.t()), default: [], derives: "validate(list)"

    sub_field :ways, list(struct()), structs: true, default: [], authorized_fields: true do
      field :key, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=40)"

      field :listens, atom(),
        default: :webhook,
        derives: "validate(enum=Atom[webhook::poll::socket])"

      field :title, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :text, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :needs, String.t()
      field :open, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :footer, String.t(), enforce: true, derives: "validate(string, not_empty)"

      sub_field :hears, list(struct()), structs: true, default: [], authorized_fields: true do
        field :text, String.t(), enforce: true, derives: "validate(string, not_empty)"

        field :answer, atom(),
          enforce: true,
          derives: "validate(enum=Atom[yes::no::never::dropped])"
      end
    end

    sub_field :steps, list(struct()), structs: true, default: [], authorized_fields: true do
      field :kind, atom(),
        enforce: true,
        derives: "validate(enum=Atom[ack::fields::auto::wait::rooms])"

      field :title, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :text, String.t(), enforce: true, derives: "validate(string, not_empty)"
      field :button, String.t()

      sub_field :link, struct(), authorized_fields: true do
        field :text, String.t(), enforce: true, derives: "validate(string, not_empty)"
        field :to, String.t(), enforce: true, derives: "validate(string, not_empty)"
      end

      field :busy, String.t()
      field :code_title, String.t()
      field :code, String.t()
      field :waiting, String.t()

      field :waits_for, atom(),
        default: :heard,
        derives: "validate(enum=Atom[heard::handshake])"

      field :got, String.t()
      field :help, list(String.t()), default: [], derives: "validate(list)"

      sub_field :fields, list(struct()), structs: true, default: [], authorized_fields: true do
        field :key, String.t(), enforce: true, derives: "validate(string, not_empty, max_len=60)"
        field :label, String.t(), enforce: true, derives: "validate(string, not_empty)"
        field :placeholder, String.t()
      end
    end
  end

  @doc "The way of `guide` the account listens in: the one it chose, else the first."
  @spec way(struct(), String.t() | nil) :: struct()
  def way(%__MODULE__{ways: [first | _rest] = ways}, key),
    do: Enum.find(ways, first, &(&1.key == key))
end
