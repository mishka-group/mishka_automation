# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Channels.SocketState do
  @moduledoc """
  What a page says of the connection a site keeps open to a chat platform (#51), from the account's row
  (`MishkaAutomation.ChannelSocket`, its `socket`): no process is asked. Nothing is drawn for an account
  whose way keeps none.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.ChannelSocket
  alias MishkaAutomationWeb.Components
  alias MishkaCmsCore.Localized

  # Sooner than this nobody waits for a time.
  @soon_s 60

  attr(:account, :map, required: true, doc: "read with its `socket`")
  attr(:way, :any, required: true, doc: "the way it listens, nil when its platform is not here")
  attr(:info, :any, required: true, doc: "its platform")
  attr(:may_connect?, :boolean, required: true)

  @doc "How the connection of one account stands, as one more of its facts."
  def fact(%{way: %{listens: :socket}, account: %{state: state, socket: socket}} = assigns)
      when state in [:connected, :paused, :failing] do
    assigns = assign(assigns, socket: socket, stands: stands(socket))

    ~H"""
    <div data-testid="channel-socket" data-state={@stands}>
      <dt class="font-semibold text-[#6f6d68]">{gettext("The connection")}</dt>
      <dd class="m-0 flex items-start gap-2 font-bold text-[#17161a]" role="status">
        <span
          class={["mt-1.5 size-2 flex-none rounded-full", dot(@stands)]}
          aria-hidden="true"
        />
        <span class="min-w-0">{sentence(@socket, @info.label)}</span>
      </dd>
      <Components.action_button
        :if={@may_connect? and @account.state != :failing and @stands == :stopped}
        class="mt-2"
        phx-click="connect_again"
        phx-value-id={@account.id}
        icon="refresh"
        data-testid="channel-socket-again"
      >
        {gettext("Try again")}
      </Components.action_button>
    </div>
    """
  end

  def fact(assigns), do: ~H""

  defp stands(%ChannelSocket{state: state}), do: state
  defp stands(_none_yet), do: :connecting

  defp dot(:ready), do: "bg-[#2e9e6b]"
  defp dot(:stopped), do: "bg-[#c2410c]"
  defp dot(_on_its_way), do: "bg-[#d99a2b]"

  @doc "How the connection `socket` to `chat` stands, in a sentence; nil is one that was not started yet."
  @spec sentence(ChannelSocket.t() | nil, String.t()) :: String.t()
  def sentence(%ChannelSocket{state: :ready, since: since}, _chat),
    do:
      gettext("One connection is kept open since {$time}.",
        time: Localized.datetime(since, :yMMMdjm)
      )

  def sentence(%ChannelSocket{state: :reconnecting, since: since, next_at: at}, chat)
      when not is_nil(at) do
    case DateTime.diff(at, since) < @soon_s do
      true ->
        gettext(
          "The connection dropped and is being opened again. {$chat} tells what was missed.",
          chat: chat
        )

      false ->
        gettext("{$chat} cannot be reached. It is tried again at {$time}.",
          chat: chat,
          time: Localized.datetime(at, :yMMMdjm)
        )
    end
  end

  def sentence(%ChannelSocket{state: :resting, next_at: at}, chat),
    do:
      gettext("{$chat} allows no new connection until {$time}. Everything else works.",
        chat: chat,
        time: Localized.datetime(at, :yMMMdjm)
      )

  def sentence(%ChannelSocket{state: :stopped} = socket, chat), do: stopped(socket, chat)
  def sentence(_not_there_yet, chat), do: gettext("Connecting to {$chat}…", chat: chat)

  defp stopped(%{why: "token"}, chat),
    do: gettext("{$chat} does not know the token of this account any more.", chat: chat)

  defp stopped(%{why: "servers"}, chat),
    do:
      gettext(
        "This account is on too many servers of {$chat} for one connection, so there is none. Everything else works.",
        chat: chat
      )

  defp stopped(%{why: "intents"}, chat),
    do:
      gettext(
        "{$chat} does not allow this account what the connection asks for, so there is none. Everything else works.",
        chat: chat
      )

  defp stopped(%{code: code}, chat) when is_integer(code),
    do:
      gettext(
        "{$chat} refused the connection with its number {$code}, which a developer has to look at. Everything else works.",
        chat: chat,
        code: to_string(code)
      )

  defp stopped(_another, chat),
    do: gettext("The connection to {$chat} stopped. Everything else works.", chat: chat)
end
