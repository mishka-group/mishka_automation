# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Message do
  @moduledoc """
  One message a site sends to a chat, in the words every platform shares (#22, ADR 0056). Who sends
  it knows no platform: `MishkaAutomation.Channels.deliver/4` takes it, and the platform of the room
  makes its own payloads of it (`c:MishkaAutomation.Channels.Platform.render/2`), as many as its
  text limit needs.

      Message.builder(%{
        text: "**Publish this post?** [Opening hours](https://site.test/hours)",
        buttons: [
          %{label: "Approve", action: "c:9f3a:yes", tone: :yes},
          %{label: "Open it", url: "https://site.test/admin"}
        ]
      })

  `text` has five marks and no more: `**bold**`, `_italic_`, `` `code` ``, `[words](https://…)` and a
  line that starts with `- `. A platform writes them its own way and escapes everything else.

  A button either opens a `url` or comes back as an `action`, never both. An action is at most 64
  bytes, the least any platform takes, and is only a name to look up: it holds no secret and no
  right, since whoever sees the message may press it. What a press may do is decided when it comes
  back (`MishkaAutomation.Channels.Heard`, `press`), for the person and the message it names.

  A button whose press needs words too says with `asks` which: `:why`, `:change` or `:answer`. A platform
  with a form of its own (`forms?` of `MishkaAutomation.Channels.Platform`) opens it, and the press comes back
  with what was typed (`text` of `MishkaAutomation.Channels.Heard`). Elsewhere the press comes back with no
  words, and whoever sent the message asks for them in a second one with `wants_reply`.

  | Field | What it is |
  |---|---|
  | `reply_to` | the platform's id of the message this one answers |
  | `thread` | the platform's id of the thread it goes in |
  | `calls` | `:nobody` when no name in its text may call that person, as an answer to a stranger has it. A platform never lets a text call everybody of a room, whatever this says |
  | `only_for` | the platform's id of the one person who may see it, where the platform can (`private?` of `MishkaAutomation.Channels.Platform`) |
  | `wants_reply` | where one person is asked to answer in words, a private chat (`:direct`) or a room (`:group`): a platform puts the message where a reply to it is heard, and in a private chat opens the reply where it can |
  | `handle` | the short-lived handle of the event it answers (`MishkaAutomation.Channels.Heard`), never in `inspect/1` |
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  @action_bytes 64

  @derive {Inspect, except: [:handle]}
  guardedstruct authorized_fields: true do
    field :text, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, not_empty, max_len=20000)"

    sub_field :buttons, list(struct()),
      structs: true,
      default: [],
      authorized_fields: true,
      main_validator: {__MODULE__, :button} do
      field :label, String.t(),
        enforce: true,
        derives: "sanitize(trim) validate(string, not_empty, max_len=64)"

      field :action, String.t()
      field :url, String.t()
      field :tone, atom(), default: :plain, derives: "validate(enum=Atom[plain::yes::no])"
      field :asks, atom(), derives: "validate(optional=[enum=Atom[why::change::answer]])"
    end

    field :reply_to, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    field :thread, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    field :calls, atom(), default: :anyone, derives: "validate(enum=Atom[anyone::nobody])"
    field :only_for, String.t(), derives: "validate(optional=[string, not_empty, max_len=200])"
    field :wants_reply, atom(), derives: "validate(optional=[enum=Atom[direct::group]])"
    field :handle, String.t(), derives: "validate(optional=[string, max_len=2000])"
  end

  @wants %{"direct" => :direct, "group" => :group}
  @asks %{"why" => :why, "change" => :change, "answer" => :answer}
  @tones %{"plain" => :plain, "yes" => :yes, "no" => :no}

  @doc """
  `message` as its row keeps it (`MishkaAutomation.ChannelDelivery`): everything but its handle,
  which is a short-lived secret.
  """
  @spec kept(t()) :: map()
  def kept(message) do
    message
    |> Map.from_struct()
    |> Map.delete(:handle)
    |> Map.update!(:buttons, fn buttons -> Enum.map(buttons, &Map.from_struct/1) end)
  end

  @doc "The message `kept/1` made, read from its row, with its `handle`."
  @spec stored(map(), String.t() | nil) :: t()
  def stored(kept, handle) do
    {:ok, message} =
      builder(%{
        text: kept["text"],
        buttons: Enum.map(kept["buttons"] || [], &stored_button/1),
        reply_to: kept["reply_to"],
        thread: kept["thread"],
        calls: if(kept["calls"] == "nobody", do: :nobody, else: :anyone),
        only_for: kept["only_for"],
        wants_reply: @wants[kept["wants_reply"]],
        handle: handle
      })

    message
  end

  defp stored_button(button),
    do: %{
      label: button["label"],
      action: button["action"],
      url: button["url"],
      tone: Map.get(@tones, button["tone"], :plain),
      asks: @asks[button["asks"]]
    }

  @typedoc "Which words a press needs."
  @type asks :: :why | :change | :answer

  @doc "The words a press may need, by the name a platform keeps on its button."
  @spec asks() :: %{String.t() => asks()}
  def asks, do: @asks

  @doc "What a person reads who is asked for the words `asks`, at most 45 characters."
  @spec asked(asks()) :: String.t()
  def asked(:why), do: gettext("Why? The workflow learns from it")
  def asked(:change), do: gettext("What should change?")
  def asked(:answer), do: gettext("Your answer")

  @doc "The most bytes a button's `action` may have."
  @spec action_bytes() :: pos_integer()
  def action_bytes, do: @action_bytes

  @doc false
  @spec button(map()) :: {:ok, map()} | {:error, map()}
  def button(attrs), do: attrs |> does() |> button(attrs)

  defp button(:ok, attrs), do: {:ok, attrs}
  defp button(message, _attrs), do: {:error, %{field: :action, action: :button, message: message}}

  defp does(%{action: action, url: url}) when is_binary(action) and is_binary(url),
    do: "A button opens an address or answers, not both."

  defp does(%{action: action}) when is_binary(action) and byte_size(action) in 1..@action_bytes,
    do: :ok

  defp does(%{action: action}) when is_binary(action),
    do: "A button's action has 1 to #{@action_bytes} bytes."

  defp does(%{url: "https://" <> host}) when host != "", do: :ok
  defp does(_neither), do: "Give the button an action or an https address."
end
