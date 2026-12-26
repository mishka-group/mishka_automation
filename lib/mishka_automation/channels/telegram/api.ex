# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Telegram.Api do
  @moduledoc """
  The Bot API of Telegram as `MishkaAutomation.Channels.Telegram` asks it: one method, one answer. Its
  address holds the token, so nothing here says the address (`MishkaAutomation.Channels.Call`).

  In a development site a bot of the practice chat that plays Telegram is answered by it
  (`MishkaAutomation.Channels.Practice.Telegram`), with no network.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.Call
  alias MishkaAutomation.Channels.Practice.Telegram, as: StandIn

  @host "https://api.telegram.org"

  @type refused :: %{code: pos_integer(), said: String.t(), more: map()}

  @doc "Asks Telegram for `method` with `params` as the bot with `token`."
  @spec call(String.t(), String.t(), map()) ::
          {:ok, term()} | {:refused, refused()} | :down | :uncertain
  def call(token, method, params \\ %{}) do
    "telegram"
    |> Call.post(method, "#{@host}/bot#{token}/#{method}", params,
      stand_in: StandIn.stand_in(token)
    )
    |> read()
  end

  defp read({:ok, %{status: 200, body: %{"ok" => true, "result" => result}}}), do: {:ok, result}
  defp read({:ok, %{status: status}}) when status >= 500, do: :down

  defp read({:ok, %{status: status, body: %{} = body}}),
    do:
      {:refused,
       %{
         code: status,
         said: body["description"] |> to_string() |> String.slice(0, 200),
         more: body["parameters"] || %{}
       }}

  defp read({:ok, _not_telegrams}), do: :uncertain
  defp read(outcome), do: outcome

  @doc "How a send or an edit that `call/3` answered ended (`t:MishkaAutomation.Channels.Platform.sent/0`)."
  @spec ended({:ok, term()} | {:refused, refused()} | :down | :uncertain) ::
          MishkaAutomation.Channels.Platform.sent()
  def ended({:ok, %{"message_id" => id}}), do: {:ok, to_string(id)}
  def ended({:ok, _done}), do: {:ok, "answered"}
  def ended(:down), do: {:down, gettext("Telegram could not be reached.")}

  def ended(:uncertain),
    do: {:uncertain, gettext("Telegram did not answer, so it may have arrived.")}

  def ended({:refused, %{code: 429, more: more}}),
    do: {:wait, seconds(more["retry_after"])}

  # Telegram answers 404 for a token it does not know.
  def ended({:refused, %{code: code}}) when code in [401, 404],
    do: {:denied, gettext("Telegram does not know this bot token any more.")}

  def ended({:refused, %{code: 403}}),
    do: {:refused, gettext("The bot may not write in this room: it was blocked or taken out.")}

  def ended({:refused, %{said: said}}),
    do: {:refused, gettext("Telegram refused the message: {$why}", why: said)}

  defp seconds(seconds) when is_integer(seconds) and seconds > 0, do: min(seconds, 86_400)
  defp seconds(_unsaid), do: 5
end
