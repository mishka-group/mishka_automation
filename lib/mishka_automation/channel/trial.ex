# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channel.Trial do
  @moduledoc """
  "Test it" of a channel a site admin made (#191): one message, really sent, as a Send a message
  step would send it (`MishkaAutomation.StepType.SendMessage.request/2`), signed by the channel's
  connection and checked by the same address rules. It is kept as a call of the connection
  (`source: :test`, with who pressed it), and the connection's last use and whether it is refused
  follow it as they follow a step's call.

  Who asks is the caller's to hold (`MishkaAutomation.Settings.ChannelTestForm`). A connection
  that is paused, has ended or is not sent refuses it with its sentence, and nothing goes out.

  ## Telemetry

    * `[:mishka_cms, :automation_channel, :tested]` after a send, with the measurement `:ms` and the
      metadata `:site_id`, `:channel` (its key) and `:outcome`: `:answered`, `:refused` or `:failed`.
  """

  alias MishkaAutomation.{Channel, Connection}
  alias MishkaAutomation.Connection.{Calls, Skips}
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.{Http, SendMessage}

  @tested [:mishka_cms, :automation_channel, :tested]

  @typedoc "How the send went: the service's status (nil when nothing answered) and why it failed."
  @type result :: %{
          outcome: :answered | :refused | :failed,
          status: integer() | nil,
          ms: non_neg_integer(),
          message: String.t() | nil,
          connection: Connection.t()
        }

  @doc "The telemetry event of a test, see the moduledoc."
  @spec tested_event() :: [atom()]
  def tested_event, do: @tested

  @doc """
  Sends one message with `values` (`"to"`, `"subject"`, `"text"`) through `channel` for `actor`:
  how it went, or `{:error, sentence}` when it could not be sent.
  """
  @spec send_one(Channel.t(), %{String.t() => String.t()}, map()) ::
          {:ok, result()} | {:error, String.t()}
  def send_one(%Channel{site_id: site_id} = channel, values, actor) do
    key = Ash.UUID.generate()

    with {:ok, request} <- SendMessage.request(channel, key),
         {:ok, opened} <- Sign.for_memory(site_id, to_string(channel.connection)),
         {:ok, url} <- Sign.address_of(opened.connection, channel.path) do
      sent =
        Http.send_once(request, values, %{url: url, attach: opened.attach}, %{
          key: key,
          site_id: site_id
        })

      {:ok, kept(sent, opened.connection, channel, %{by_id: actor.id, url: url})}
    else
      {:error, _why, sentence} -> {:error, sentence}
      {:error, _errors} -> {:error, SendMessage.missing()}
    end
  end

  defp kept({response, answer, ms}, connection, channel, call) do
    method = channel.method |> Atom.to_string() |> String.upcase()
    call = Map.merge(call, %{source: :test, method: method, ms: ms})
    row = Calls.row(connection, response, answer, call)

    :ok = Calls.record(connection, response, answer, call)
    used(connection, row.status)

    :telemetry.execute(@tested, %{ms: ms}, %{
      site_id: channel.site_id,
      channel: Channel.key(channel),
      outcome: row.outcome
    })

    row
    |> Map.take([:outcome, :status, :ms, :message])
    |> Map.put(:connection, connection)
  end

  defp used(connection, status) do
    MishkaAutomation.connection_used!(connection, Skips.refused?(status),
      tenant: connection.site_id,
      authorize?: false
    )

    if Skips.verdict(status) == :taken, do: Skips.answered(connection), else: :ok
  end
end
