# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Channels.Call do
  @moduledoc """
  One request of this site to a chat platform, for a platform that is reached over HTTP: a JSON body
  sent to the platform's own fixed address, tried once, and answered so that a send never guesses
  (`t:MishkaAutomation.Channels.Platform.sent/0`):

    * `{:ok, answer}`: the platform answered, whatever it said, with its `status`, its `body` and its
      `headers` (`header/2`);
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

  @type answered :: %{
          status: pos_integer(),
          body: term(),
          headers: %{optional(String.t()) => [String.t()]}
        }
  @type answer :: {:ok, answered()} | :down | :uncertain

  @doc "The telemetry event of a request."
  @spec event() :: [atom()]
  def event, do: @event

  @doc """
  Sends `params` to `url` with POST, as JSON. Options: `as: :form` for a platform that reads a form,
  `headers:` and `stand_in:`.
  """
  @spec post(String.t(), String.t(), String.t(), map(), keyword()) :: answer()
  def post(platform, name, url, params, opts \\ []),
    do: request(:post, platform, name, url, params, opts)

  @doc "As `post/5` with another verb; `params` is a list for a platform that takes one, nil for no body."
  @spec request(atom(), String.t(), String.t(), String.t(), map() | [map()] | nil, keyword()) ::
          answer()
  def request(verb, platform, name, url, params, opts) do
    started = System.monotonic_time(:millisecond)

    answer =
      params
      |> body(opts)
      |> Kernel.++(
        method: verb,
        url: url,
        headers: Keyword.get(opts, :headers, []),
        receive_timeout: @timeout_ms,
        retry: false,
        redirect: false
      )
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

  defp body(nil, _opts), do: []
  defp body(params, opts), do: [{Keyword.get(opts, :as, :json), params}]

  defp played(options, nil), do: options

  defp played(options, stand_in),
    do: options |> Keyword.drop([:plug, :adapter]) |> Keyword.put(:adapter, stand_in)

  defp answered({:ok, %{status: status, body: body, headers: headers}}),
    do: {:ok, %{status: status, body: body, headers: headers}}

  defp answered({:error, %{reason: reason}}) when reason in @unsent, do: :down
  defp answered({:error, %{reason: {:tls_alert, _alert}}}), do: :down
  defp answered({:error, _cut}), do: :uncertain

  defp outcome({:ok, %{status: status}}), do: %{outcome: :answered, status: status}
  defp outcome(outcome), do: %{outcome: outcome}

  @doc "The header `name`, in small letters, of an answer; nil when it has none."
  @spec header(answered(), String.t()) :: String.t() | nil
  def header(%{headers: headers}, name), do: headers |> Map.get(name, []) |> List.first()

  @doc "How long an answer asks to wait, in seconds, by its `retry-after`: 5 when it says nothing, a day at most."
  @spec wait(answered()) :: pos_integer()
  def wait(answer) do
    case answer |> header("retry-after") |> to_string() |> Integer.parse() do
      {seconds, _rest} when seconds > 0 -> min(seconds, 86_400)
      _unsaid -> 5
    end
  end
end
