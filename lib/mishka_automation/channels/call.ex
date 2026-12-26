# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Call do
  @moduledoc """
  One request of this site to a chat platform, for a platform that is reached over HTTP: a JSON body
  posted to the platform's own fixed address, tried once, and answered so that a send never guesses
  (`t:MishkaAutomation.Channels.Platform.sent/0`):

    * `{:ok, status, body}`: the platform answered, whatever it said;
    * `:down`: no connection was made, so nothing was sent;
    * `:uncertain`: the request went out and no whole answer came back.

  The address and the headers hold the account's secret, so neither is ever in an answer, a log or
  the telemetry; `name`, the platform's own name of what is asked, stands for them.

  `config :mishka_automation, :req_options` is merged into the request, as for every step that
  reaches a server. `stand_in:` is a function that answers in the platform's place
  (`t:Req.Request.t/0` in, `{request, response_or_error}` out): the practice chat of a development
  site.

  ## Telemetry

  `[:mishka_cms, :automation_channel, :request]` once a request ended, with `:ms`, and `:platform`,
  `:name` and `:outcome` (`:answered` with its `:status`, `:down` or `:uncertain`).
  """

  @event [:mishka_cms, :automation_channel, :request]
  @timeout_ms 15_000

  # What fails before a request is on its way.
  @unsent [:econnrefused, :nxdomain, :ehostunreach, :enetunreach, :enotconn]

  @type answer :: {:ok, pos_integer(), term()} | :down | :uncertain

  @doc "The telemetry event of a request."
  @spec event() :: [atom()]
  def event, do: @event

  @doc "Posts `json` to `url`. Options: `headers:`, `stand_in:`."
  @spec post(String.t(), String.t(), String.t(), map(), keyword()) :: answer()
  def post(platform, name, url, json, opts \\ []) do
    started = System.monotonic_time(:millisecond)

    answer =
      [
        method: :post,
        url: url,
        json: json,
        headers: Keyword.get(opts, :headers, []),
        receive_timeout: @timeout_ms,
        retry: false,
        redirect: false
      ]
      |> Keyword.merge(Application.get_env(:mishka_automation, :req_options, []))
      |> played(opts[:stand_in])
      |> Req.request()
      |> answered()

    :telemetry.execute(
      @event,
      %{ms: System.monotonic_time(:millisecond) - started},
      Map.merge(%{platform: platform, name: name}, outcome(answer))
    )

    answer
  end

  defp played(options, nil), do: options

  defp played(options, stand_in),
    do: options |> Keyword.drop([:plug, :adapter]) |> Keyword.put(:adapter, stand_in)

  defp answered({:ok, %{status: status, body: body}}), do: {:ok, status, body}
  defp answered({:error, %{reason: reason}}) when reason in @unsent, do: :down
  defp answered({:error, %{reason: {:tls_alert, _alert}}}), do: :down
  defp answered({:error, _cut}), do: :uncertain

  defp outcome({:ok, status, _body}), do: %{outcome: :answered, status: status}
  defp outcome(outcome), do: %{outcome: outcome}
end
