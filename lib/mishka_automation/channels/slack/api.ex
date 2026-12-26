# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Slack.Api do
  @moduledoc """
  The Web API of Slack as `MishkaAutomation.Channels.Slack` asks it: one method, one answer. The token
  goes in a header, never in an address or a body (`MishkaAutomation.Channels.Call`).

  Slack answers most refusals with a 200 and `ok: false`, so its word for it is read, not the status.
  Two of its words say that the message may have been written all the same: those are uncertain.

  In a development site an app of the practice chat that plays Slack is answered by it
  (`MishkaAutomation.Channels.Practice.Slack`), with no network.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Channels.{Call, Platform}
  alias MishkaAutomation.Channels.Practice.Slack, as: StandIn

  @host "https://slack.com/api/"
  # These two read their arguments from a form alone.
  @forms ~w(users.info conversations.info)

  @unknown ~w(invalid_auth not_authed account_inactive token_revoked token_expired)
  @not_allowed ~w(missing_scope not_allowed_token_type no_scopes team_access_not_granted access_denied)
  @later ~w(service_unavailable team_added_to_org external_channel_migrating request_timeout)
  @maybe ~w(fatal_error internal_error)
  @slower ~w(ratelimited rate_limited)
  @outside ~w(channel_not_found not_in_channel no_permission user_not_in_channel)
  @archived ~w(is_archived is_inactive)

  @typedoc "How a call ended: Slack's own answer, its word for a refusal, or no answer."
  @type answer ::
          {:ok, map()} | {:refused, String.t()} | {:wait, pos_integer()} | :down | :uncertain

  @doc "Asks Slack for `method` with `params` as the bot with `token`."
  @spec call(String.t(), String.t(), map()) :: answer()
  def call(token, method, params), do: token |> ask(method, params) |> read()

  @doc "Who `token` belongs to, and the scopes it has, as Slack says them with every answer."
  @spec who(String.t()) :: {:ok, map(), [String.t()]} | {:refused, String.t()} | :unanswered
  def who(token) do
    answer = ask(token, "auth.test", %{})

    case read(answer) do
      {:ok, who} -> {:ok, who, scopes(answer)}
      {:refused, why} -> {:refused, why}
      _unanswered -> :unanswered
    end
  end

  defp ask(token, method, params) do
    Call.post("slack", method, @host <> method, params,
      headers: %{"authorization" => "Bearer " <> token},
      as: if(method in @forms, do: :form, else: :json),
      stand_in: StandIn.stand_in(token)
    )
  end

  defp scopes({:ok, answer}),
    do:
      answer
      |> Call.header("x-oauth-scopes")
      |> to_string()
      |> String.split([",", " "], trim: true)

  defp read({:ok, %{status: 429} = answer}), do: {:wait, seconds(answer)}
  defp read({:ok, %{status: status}}) when status >= 500, do: :down
  defp read({:ok, %{body: %{"ok" => true} = body}}), do: {:ok, body}
  defp read({:ok, %{body: %{"ok" => false, "error" => why}} = answer}), do: refused(why, answer)
  defp read({:ok, _not_slacks}), do: :uncertain
  defp read(outcome), do: outcome

  defp refused(why, answer) when why in @slower, do: {:wait, seconds(answer)}
  defp refused(why, _answer) when why in @later, do: :down
  defp refused(why, _answer) when why in @maybe, do: :uncertain
  defp refused(why, _answer), do: {:refused, why |> to_string() |> String.slice(0, 80)}

  defp seconds(answer) do
    case answer |> Call.header("retry-after") |> to_string() |> Integer.parse() do
      {seconds, _rest} when seconds > 0 -> min(seconds, 86_400)
      _unsaid -> 5
    end
  end

  @doc "How a send or an edit that `call/3` answered ended (`t:MishkaAutomation.Channels.Platform.sent/0`)."
  @spec ended(answer()) :: Platform.sent()
  def ended({:ok, %{"ts" => id}}), do: {:ok, id}
  def ended({:ok, %{"message_ts" => id}}), do: {:ok, id}
  def ended({:ok, _done}), do: {:ok, "answered"}
  def ended({:wait, seconds}), do: {:wait, seconds}
  def ended(:down), do: {:down, gettext("Slack could not be reached.")}

  def ended(:uncertain),
    do: {:uncertain, gettext("Slack did not answer, so it may have arrived.")}

  def ended({:refused, why}) when why in @unknown,
    do: {:denied, gettext("Slack does not know this bot token any more.")}

  def ended({:refused, why}) when why in @not_allowed,
    do: {:denied, gettext("The app may not write in Slack any more: {$why}", why: why)}

  def ended({:refused, why}) when why in @outside,
    do: {:refused, gettext("The bot is not in this room, or the room is gone. Invite it again.")}

  def ended({:refused, why}) when why in @archived,
    do: {:refused, gettext("This channel is archived in Slack.")}

  def ended({:refused, why}),
    do: {:refused, gettext("Slack refused the message: {$why}", why: why)}

  @doc "Whether Slack's word `why` says that it does not know the token."
  @spec unknown?(String.t()) :: boolean()
  def unknown?(why), do: why in @unknown
end
