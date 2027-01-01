# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.Api do
  @moduledoc """
  One call to GitHub's REST API, signed by a site's connection of the kind `github`
  (`MishkaAutomation.Coding.Hosts.GitHub.Token`) and sent through `MishkaAutomation.StepType.Net`,
  so its address is checked as every step's is.

  `open/1` makes the client of a connection; a step makes its own from
  `MishkaAutomation.sign_connection/4`, with `heard`, which is told of every call. The secret stays
  inside `attach` and is in no answer, no failure and no line.

  An answer that is not a 2xx is a `t:failure/0`: one sentence, the status the call stands for
  (429 for every "wait", also when GitHub says it with a 403), and whether another try may pass
  (`MishkaAutomation.Coding.Hosts.GitHub.Words.failure/3`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Coding.Hosts.GitHub.Words
  alias MishkaAutomation.Connection
  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @version "2026-03-10"
  @timeout_ms 10_000
  @text_timeout_ms 30_000

  @typedoc "Why a call has no answer to use."
  @type failure :: %{message: String.t(), status: pos_integer() | nil, retryable: boolean()}

  @typedoc "A call that was made, for `heard`: `may_miss?` says that a 404 is one of its good answers (`may_miss/1`)."
  @type call :: %{
          method: String.t(),
          url: String.t(),
          ms: non_neg_integer(),
          may_miss?: boolean()
        }

  @typedoc "What `heard` is told a call was answered with."
  @type answer :: {:ok, Req.Response.t()} | {:refused | :error, String.t()}

  @typedoc "A connection that may be used now, and who hears of its calls."
  @type client :: %{
          connection: Connection.t(),
          attach: (Req.Request.t() -> Req.Request.t()),
          heard: (call(), answer() -> any()),
          may_miss?: boolean()
        }

  @doc "The client of `connection`, or why it may not be used now."
  @spec open(Connection.t()) :: {:ok, client()} | {:error, failure()}
  def open(%Connection{} = connection) do
    signed =
      connection
      |> Ash.load!(:health, authorize?: false, lazy?: true)
      |> Sign.for_test()

    case signed do
      {:ok, %{attach: attach}} ->
        {:ok, client(connection, attach)}

      {:ok, :not_sent} ->
        {:error, final(gettext("This connection does not sign in to GitHub."))}

      {:error, _why, sentence} ->
        {:error, final(sentence)}
    end
  end

  @doc "The client of a connection already opened; `heard` is told of every call."
  @spec client(Connection.t(), function(), (call(), answer() -> any())) :: client()
  def client(connection, attach, heard \\ fn _call, _answer -> :ok end),
    do: %{connection: connection, attach: attach, heard: heard, may_miss?: false}

  @doc """
  The client for a question whose answer may be "not there", such as whether a branch was pushed yet:
  its 404 is still a failure to who asks, and `heard` learns that it is no fault of the connection.
  """
  @spec may_miss(client()) :: client()
  def may_miss(client), do: %{client | may_miss?: true}

  @doc "Asks for `path` with `params`; `what` names the thing in the sentence of a failure."
  @spec get(client(), String.t(), String.t(), keyword()) ::
          {:ok, Req.Response.t()} | {:error, failure()}
  def get(client, path, what, params \\ [])
  def get(client, path, what, []), do: ask(client, "GET", path, nil, what)

  def get(client, path, what, params),
    do: ask(client, "GET", path <> "?" <> URI.encode_query(params), nil, what)

  @doc """
  The text at `path`, such as the log of a job, at most `most` bytes of it. GitHub sends such a
  question on to a store of its own, which gets no sign-in.
  """
  @spec text(client(), String.t(), String.t(), pos_integer()) ::
          {:ok, String.t()} | {:error, failure()}
  def text(client, path, what, most) do
    more = %{raw: true, most: most, timeout_ms: @text_timeout_ms}

    with {:ok, %{body: body}} <- ask(client, "GET", path, nil, what, more), do: {:ok, body}
  end

  @doc "Sends `body` as JSON to `path`."
  @spec post(client(), String.t(), String.t(), map()) ::
          {:ok, Req.Response.t()} | {:error, failure()}
  def post(client, path, what, body),
    do: ask(client, "POST", path, JSON.encode!(body), what)

  @doc "A failure another try would only repeat."
  @spec final(String.t()) :: failure()
  def final(message), do: %{message: message, status: nil, retryable: false}

  defp ask(%{connection: connection} = client, method, path, body, what, more \\ %{}) do
    case Sign.address_of(connection, path) do
      {:ok, url} ->
        started = System.monotonic_time(:millisecond)

        answer =
          %{
            method: method,
            url: url,
            headers: headers(body),
            body: body,
            attach: client.attach,
            timeout_ms: @timeout_ms,
            site_id: connection.site_id
          }
          |> Map.merge(more)
          |> Net.request()

        ms = System.monotonic_time(:millisecond) - started
        call = %{method: method, url: url, ms: ms, may_miss?: client.may_miss?}
        client.heard.(call, answer)
        read(answer, what, connection.site_id, more[:raw] == true)

      {:error, _why, sentence} ->
        {:error, final(sentence)}
    end
  end

  # GitHub refuses a request without a user agent.
  defp headers(nil),
    do: %{
      "accept" => "application/vnd.github+json",
      "x-github-api-version" => @version,
      "user-agent" => "mishka-automation"
    }

  defp headers(_body), do: nil |> headers() |> Map.put("content-type", "application/json")

  defp read({:ok, %{status: status, body: body} = response}, _what, _site_id, false)
       when status in 200..299 and (is_map(body) or is_list(body)),
       do: {:ok, response}

  defp read({:ok, %{status: status, body: body} = response}, _what, _site_id, true)
       when status in 200..299 and is_binary(body),
       do: {:ok, response}

  defp read({:ok, response}, what, site_id, _text?),
    do: {:error, Words.failure(response, what, site_id)}

  defp read({:refused, sentence}, _what, _site_id, _text?), do: {:error, final(sentence)}

  defp read({:error, sentence}, _what, _site_id, _text?),
    do: {:error, %{message: sentence, status: nil, retryable: true}}
end
