# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Discord.Api do
  @moduledoc """
  The HTTP API of Discord, version 10, as `MishkaAutomation.Channels.Discord` asks it: one call, one
  answer. The token of the bot goes in a header. What answers one interaction goes by the token of that
  interaction, in its address and with no other proof (`answer/5`), so neither is ever in a log
  (`MishkaAutomation.Channels.Call`).

  A 401 says that Discord does not know the bot. A 403 is about one channel, where the bot may not
  write, so it refuses that message and says nothing of the account.

  In a development site an application of the practice chat that plays Discord is answered by it
  (`MishkaAutomation.Channels.Practice.Discord`), with no network.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.{Call, Platform}
  alias MishkaAutomation.Channels.Practice.Discord, as: StandIn

  @host "https://discord.com/api/v10"

  @no_channel [10_003, 50_001]
  @may_not [50_013, 50_007]
  @no_message 10_008

  @typedoc "How a call ended: Discord's own answer, its number for a refusal, or no answer."
  @type answer ::
          {:ok, term()}
          | {:refused, pos_integer(), integer()}
          | {:wait, pos_integer()}
          | :down
          | :uncertain

  @doc "Asks Discord with `verb` for `path`, called `name` in the telemetry, as the bot with `token`."
  @spec call(String.t(), atom(), String.t(), String.t(), term()) :: answer()
  def call(token, verb, name, path, params \\ nil),
    do: ask(token, verb, name, path, params, %{"authorization" => "Bot " <> token})

  @doc "Asks what the token of one interaction may: `path` holds it, and no other proof goes along."
  @spec answer(String.t(), atom(), String.t(), String.t(), map()) :: answer()
  def answer(token, verb, name, path, params), do: ask(token, verb, name, path, params, %{})

  @doc "Where the kept connection of the bot with `token` goes, and how many sign-ins it has left today."
  @spec gateway(String.t()) :: answer()
  def gateway(token), do: call(token, :get, "gateway", "/gateway/bot")

  defp ask(token, verb, name, path, params, proof) do
    verb
    |> Call.request("discord", name, @host <> path, params,
      headers: Map.put(proof, "user-agent", agent()),
      stand_in: StandIn.stand_in(token)
    )
    |> read()
  end

  # Discord blocks a client that does not say who it is in this shape.
  defp agent,
    do: "DiscordBot (https://mishka.tools, #{Application.spec(:mishka_automation, :vsn)})"

  defp read({:ok, %{status: status, body: body}}) when status in 200..299, do: {:ok, body}
  defp read({:ok, %{status: 429} = answer}), do: {:wait, seconds(answer)}
  defp read({:ok, %{status: status}}) when status >= 500, do: :down

  defp read({:ok, %{status: status, body: %{"code" => code}}}) when is_integer(code),
    do: {:refused, status, code}

  # A page in place of an answer is of the guard before Discord, which let nothing through.
  defp read({:ok, %{status: 403}}), do: :down
  defp read({:ok, %{status: status}}), do: {:refused, status, 0}
  defp read(outcome), do: outcome

  defp seconds(%{body: %{"retry_after" => seconds}}) when is_number(seconds) and seconds > 0,
    do: seconds |> ceil() |> min(86_400)

  defp seconds(answer), do: Call.wait(answer)

  @doc "How a send or an edit that was answered so ended (`t:MishkaAutomation.Channels.Platform.sent/0`)."
  @spec ended(answer()) :: Platform.sent()
  def ended({:ok, %{"id" => id}}), do: {:ok, id}
  def ended({:ok, _done}), do: {:ok, "answered"}
  def ended({:wait, seconds}), do: {:wait, seconds}
  def ended(:down), do: {:down, gettext("Discord could not be reached.")}

  def ended(:uncertain),
    do: {:uncertain, gettext("Discord did not answer, so it may have arrived.")}

  def ended({:refused, 401, _code}),
    do: {:denied, gettext("Discord does not know this bot token any more.")}

  def ended({:refused, _status, code}) when code in @no_channel,
    do:
      {:refused,
       gettext("The bot does not see this channel, or the channel is gone. Invite it again.")}

  def ended({:refused, _status, code}) when code in @may_not,
    do: {:refused, gettext("The bot may not write there. Give its role \"Send Messages\" in it.")}

  def ended({:refused, _status, @no_message}),
    do: {:refused, gettext("This message is gone in Discord.")}

  def ended({:refused, _status, code}),
    do:
      {:refused,
       gettext("Discord refused the message, with its number {$code}.", code: to_string(code))}
end
