# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Said do
  @moduledoc """
  What a model provider's failed call means, in the words a person reads: the one place the model
  call (`MishkaAutomation.AI.Call`), Knowledge's embedder and its reranker
  (`MishkaAutomation.Knowledge.Embedder.ReqLlm`, `MishkaAutomation.Knowledge.Reranker.ReqLlm`) turn
  a ReqLLM error into an answer.

  `heard/2` sorts an error into what the caller does next:

    * `{:snooze, seconds}`: the provider asked to slow down (429, 503 or 529); the work waits and
      is tried again by its own job, never inside the call. `seconds` is the provider's
      `retry-after` when it sends one (capped at an hour), else the caller's `slow_down` default;
    * `{:key_refused, sentence}`: the provider refused the key (401, 403);
    * `{:error, sentence}`: anything else, with the provider's own reason: its HTTP status and the
      message of its answer ("The provider answered 400: API key not valid."), or what kept it from
      answering. Its `could_not` sentence, a function of the reason, words the rest.

  A stream's failure (`ReqLLM.Error.API.Stream`) is read as the failure inside it, so a stream
  answering 400 says "The provider answered 400: …" as a text call does, and a stream's 429
  snoozes.

  `passing?/1` says whether a failure may pass on its own, so the model call asks again
  (`MishkaAutomation.AI.Call`), and `unheard?/1` whether the question was sent and may be billed all
  the same.

  `warn/2` writes one line of a failed call to the server's log: the provider, the model, the site, the
  status and what kind of failure it was, and nothing of what was sent or answered. ReqLLM's own
  lines, which hold the answer, are off (`MishkaAutomation.Application`).

  The key is cut out of every sentence wherever the provider repeated it, as it is and
  URL-encoded (`without/2`, `cut/2`), and a sentence is at most 400 characters.
  """

  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias ReqLLM.Error.API

  @slow_down [429, 503, 529]
  @refused [401, 403]
  @hour 3600
  @broken [
    Finch.TransportError,
    Mint.TransportError,
    Mint.HTTPError,
    Req.TransportError,
    Req.HTTPError
  ]
  @passing_codes ~w(api_error overloaded_error timeout_error)

  @typedoc "What a failed call means for its caller."
  @type heard :: {:snooze, pos_integer()} | {:key_refused, String.t()} | {:error, String.t()}

  @doc """
  What `error` means (see the moduledoc). `opts`: `secret` (the key to cut out), `slow_down`
  (seconds to wait when the provider names none, 30 by default), `timeout` (the call's receive
  timeout in milliseconds, for "did not answer within"), `waited` (the milliseconds the call took,
  see `The time` below), `tries` (how many times it was sent), `started?` (a stream had begun its
  answer) and `could_not` (a function of a reason answering the sentence for any other failure).

  ## The time

  Connecting has a limit of its own, seconds where the answer has minutes, and both fail as a
  timeout. A failure that says it was connecting, or that came before `timeout` had passed, says the
  connection timed out and after how long; one that waited the whole `timeout` says the provider did
  not answer within it, or that it stopped in the middle of its answer. A connection that was closed
  says so. The time is the last try's, so a call sent more than once says how many times.

      iex> connecting = %Finch.TransportError{reason: :timeout, phase: :connect}
      iex> MishkaAutomation.AI.Said.heard(connecting, timeout: 120_000)
      {:error, "The connection to the provider timed out."}
  """
  @spec heard(term(), keyword()) :: heard()
  def heard(%API.Stream{cause: %API.Request{} = cause}, opts), do: heard(cause, opts)

  def heard(%API.Request{status: status} = error, opts) when status in @slow_down,
    do: {:snooze, retry_after(error.headers) || Keyword.get(opts, :slow_down, 30)}

  def heard(%API.Request{status: status}, _opts) when status in @refused,
    do: {:key_refused, refused_key()}

  def heard(error, opts),
    do: {:error, error |> why(opts) |> without(opts[:secret])}

  @doc """
  Whether `error` is a failure that may pass on its own when the same call is sent again: the
  provider did not answer in time, answered a server error (a 5xx that is not a slow down), said
  one inside a stream, or the connection broke. A slow down, a refused key and a request the
  provider does not take are not.

      iex> MishkaAutomation.AI.Said.passing?(%ReqLLM.Error.API.Request{status: 502})
      true
      iex> MishkaAutomation.AI.Said.passing?(%ReqLLM.Error.API.Request{status: 429})
      false
      iex> MishkaAutomation.AI.Said.passing?(%ReqLLM.Error.API.Request{status: 400})
      false
  """
  @spec passing?(term()) :: boolean()
  def passing?(%API.Stream{cause: cause}) when not is_nil(cause), do: passing?(cause)

  def passing?(%API.Request{status: status}) when is_integer(status),
    do: status >= 500 and status not in @slow_down

  def passing?(%API.Request{provider_code: code}) when code in @passing_codes, do: true
  def passing?(%API.Request{cause: cause}) when not is_nil(cause), do: passing?(cause)
  def passing?(%API.Timeout{}), do: true
  def passing?(%{__struct__: module}) when module in @broken, do: true
  def passing?(error), do: error in [:timeout, {:error, :timeout}]

  @doc """
  Whether `error` says a question was sent and its answer never came, so the provider may have
  worked on it: its time ended, or the connection broke. One that ended while it was still connecting was
  never sent.

      iex> MishkaAutomation.AI.Said.unheard?(%Finch.TransportError{reason: :timeout})
      true
      iex> MishkaAutomation.AI.Said.unheard?(%Finch.TransportError{reason: :timeout, phase: :connect})
      false
      iex> MishkaAutomation.AI.Said.unheard?(%ReqLLM.Error.API.Request{status: 502})
      false
  """
  @spec unheard?(term()) :: boolean()
  def unheard?(%API.Stream{cause: cause}) when not is_nil(cause), do: unheard?(cause)
  def unheard?(%API.Request{status: status}) when is_integer(status), do: false
  def unheard?(%API.Request{cause: cause}) when not is_nil(cause), do: unheard?(cause)
  def unheard?(%{phase: :connect}), do: false

  def unheard?(%{reason: reason}) when reason in [:econnrefused, :nxdomain, :ehostunreach],
    do: false

  def unheard?(%API.Timeout{}), do: true
  def unheard?(%{__struct__: module}) when module in @broken, do: true
  def unheard?(error), do: error in [:timeout, {:error, :timeout}]

  @doc """
  Whether `sentence` (`heard/2`) says the provider turned the request itself down (400, 404, 413 or
  422): the same one would be turned down again, so a step ends with it and is not tried again.

      iex> MishkaAutomation.AI.Said.turned_down?("The provider answered 400: Bad input.")
      true
      iex> MishkaAutomation.AI.Said.turned_down?("The provider answered 502: Bad gateway.")
      false
  """
  @spec turned_down?(term()) :: boolean()
  def turned_down?(sentence) when is_binary(sentence),
    do: sentence =~ ~r/The provider answered 4(00|04|13|22):/

  def turned_down?(_other), do: false

  @doc """
  What the provider answered when `sentence` (`heard/2`) says that nothing answers this kind of call
  at the address (404, 405 or 501), as `"404: Not Found"`; nil for any other failure.

      iex> MishkaAutomation.AI.Said.nothing_there("The provider answered 404: Not Found")
      "404: Not Found"
      iex> MishkaAutomation.AI.Said.nothing_there("The provider answered 400: Bad input.")
      nil
  """
  @spec nothing_there(String.t()) :: String.t() | nil
  def nothing_there(sentence) do
    case Regex.run(~r/The provider answered ((?:404|405|501): .*)/s, sentence) do
      [_all, answered] -> answered
      nil -> nil
    end
  end

  @doc """
  Logs that a call failed with `error`, one warning for each time it was sent. `call` names its
  `provider` (the slug), its `model` and its `site_id`.
  """
  @spec warn(term(), %{provider: String.t(), model: String.t(), site_id: String.t()}) :: :ok
  def warn(error, call) do
    Logger.warning(
      "[mishka_automation] a call of a model provider failed: provider #{call.provider}, " <>
        "model #{call.model}, site #{call.site_id}, #{kind(error)}"
    )
  end

  @doc """
  What kind of failure `error` is, for a log line.

      iex> MishkaAutomation.AI.Said.kind(%ReqLLM.Error.API.Request{status: 502})
      "status 502, a server error"
      iex> MishkaAutomation.AI.Said.kind(%ReqLLM.Error.API.Request{status: 429})
      "status 429, asked to slow down"
      iex> MishkaAutomation.AI.Said.kind(%Finch.TransportError{reason: :timeout})
      "no answer in time"
  """
  @spec kind(term()) :: String.t()
  def kind(%API.Stream{cause: cause}) when not is_nil(cause), do: kind(cause)

  def kind(%API.Request{status: status}) when is_integer(status),
    do: "status #{status}, " <> answered(status)

  def kind(%API.Request{cause: cause}) when not is_nil(cause), do: kind(cause)
  def kind(%API.Request{provider_code: code}) when code in @passing_codes, do: "a server error"
  def kind(%API.Timeout{}), do: "no answer in time"
  def kind(%{reason: :timeout}), do: "no answer in time"
  def kind(%{reason: reason}) when is_atom(reason), do: "no connection, #{inspect(reason)}"
  def kind(error), do: Raised.kinds(error)

  defp answered(status) when status in @slow_down, do: "asked to slow down"
  defp answered(status) when status in @refused, do: "the key was refused"
  defp answered(status) when status >= 500, do: "a server error"
  defp answered(_status), do: "the request was turned down"

  @doc "The sentence of a provider that refused the key."
  @spec refused_key() :: String.t()
  def refused_key, do: gettext("The provider refused the key.")

  # The provider's own reason: its status and the message of its answer, else what kept it from
  # answering.
  defp why(%API.Request{status: status} = error, _opts) when is_integer(status),
    do:
      plain("default", gettext_noop("The provider answered {$status}: {$message}"),
        status: status,
        message: said(error.response_body) || reason(error)
      )

  defp why(%API.Request{cause: cause}, opts) when is_exception(cause), do: why(cause, opts)
  defp why(%API.Stream{cause: cause}, opts) when not is_nil(cause), do: why(cause, opts)

  defp why(%API.Timeout{kind: :connect, timeout: limit}, opts),
    do: opts |> Keyword.put_new(:waited, limit) |> unconnected()

  defp why(%API.Timeout{timeout: limit}, opts) when is_integer(limit),
    do: opts |> Keyword.merge(timeout: limit, waited: nil) |> late()

  defp why(%API.Timeout{}, opts), do: late(opts)
  defp why(%{phase: :connect, reason: :timeout}, opts), do: unconnected(opts)
  defp why(%{reason: :timeout}, opts), do: late(opts)
  defp why(:timeout, opts), do: late(opts)
  defp why(%{reason: :closed}, opts), do: closed(opts)
  defp why(:closed, opts), do: closed(opts)

  defp why(error, opts) when is_exception(error),
    do: could_not(opts, Exception.message(error))

  defp why(error, opts), do: could_not(opts, inspect(error))

  # ReqLLM names the wire ("Openai API error") for an answer that gives no reason.
  defp reason(%{reason: reason}) do
    case is_binary(reason) and not String.ends_with?(reason, " API error") do
      true -> reason
      false -> gettext("no reason given")
    end
  end

  defp could_not(opts, reason) do
    case Keyword.get(opts, :could_not) do
      words when is_function(words, 1) -> words.(reason)
      nil -> gettext("The provider could not answer: {$why}", why: reason)
    end
  end

  defp late(opts) do
    limit = Keyword.get(opts, :timeout, 30_000)

    cond do
      # The timers of a call fire a few milliseconds apart.
      is_integer(opts[:waited]) and opts[:waited] + 100 < limit ->
        unconnected(opts)

      opts[:started?] ->
        gettext(
          "The provider stopped in the middle of its answer: nothing more came for {$seconds} seconds.",
          seconds: div(limit, 1000)
        )

      true ->
        "The provider did not answer within {$seconds} seconds."
        |> gettext(seconds: div(limit, 1000))
        |> tried(opts)
    end
  end

  defp unconnected(opts), do: opts[:waited] |> seconds() |> unconnected_after() |> tried(opts)

  defp unconnected_after(nil),
    do: gettext("The connection to the provider timed out.")

  defp unconnected_after(seconds),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The connection to the provider timed out after 1 second.}}\n* {{The connection to the provider timed out after {$count} seconds.}}",
        count: seconds
      )

  defp closed(opts), do: opts[:waited] |> seconds() |> closed_after() |> tried(opts)

  defp closed_after(nil),
    do: gettext("The connection to the provider was closed before its answer was complete.")

  defp closed_after(seconds),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The connection to the provider was closed after 1 second, before its answer was complete.}}\n* {{The connection to the provider was closed after {$count} seconds, before its answer was complete.}}",
        count: seconds
      )

  # Under half a second is no time to tell.
  defp seconds(waited) when is_integer(waited) and waited >= 500, do: round(waited / 1000)
  defp seconds(_unknown), do: nil

  defp tried(sentence, opts) do
    case Keyword.get(opts, :tries, 1) do
      1 -> sentence
      tries -> gettext("{$said} It was sent {$tries} times.", said: sentence, tries: tries)
    end
  end

  @doc """
  The message of a provider's error answer: the `error.message` of OpenAI's and Anthropic's
  shape, a plain `error`, `message` or `detail` (a server written with FastAPI), or the first of a
  list; nil when it has none.
  """
  @spec said(term()) :: String.t() | nil
  def said(%{"error" => %{"message" => message}}) when is_binary(message), do: message
  def said(%{"error" => message}) when is_binary(message), do: message
  def said(%{"message" => message}) when is_binary(message), do: message
  def said(%{"detail" => message}) when is_binary(message), do: message
  def said([first | _rest]), do: said(first)

  def said(body) when is_binary(body) do
    case JSON.decode(body) do
      {:ok, decoded} when is_map(decoded) or is_list(decoded) -> said(decoded)
      _plain -> nil
    end
  end

  def said(_body), do: nil

  @doc "`sentence` without `secret` (`cut/2`), at most 400 characters."
  @spec without(String.t(), String.t() | nil) :: String.t()
  def without(sentence, secret), do: sentence |> cut(secret) |> String.slice(0, 400)

  @doc """
  `text` with every copy of `secret` replaced by `[key]`: as it is, and URL-encoded (as a query
  string or a form carries it). `text` is read as bytes, so a binary that is not valid UTF-8 is
  cut too.

      iex> MishkaAutomation.AI.Said.cut("key=sk%2Fa%2Bb and sk/a+b", "sk/a+b")
      "key=[key] and [key]"
  """
  @spec cut(binary(), String.t() | nil) :: binary()
  def cut(text, secret) when is_binary(secret) and secret != "",
    do: cut_compiled(text, pattern(secret))

  def cut(text, _secret), do: text

  @doc """
  `cut/2` with the secret's compiled `pattern/1`, made once for many texts: one scan of `text`,
  and a copy only when it holds the key.

      iex> pattern = MishkaAutomation.AI.Said.pattern("sk-1")
      iex> MishkaAutomation.AI.Said.cut_compiled(<<255, "sk-1 and sk-2">>, pattern)
      <<255, "[key] and sk-2">>
  """
  @spec cut_compiled(binary(), :binary.cp()) :: binary()
  def cut_compiled(text, pattern) do
    case :binary.match(text, pattern) do
      :nomatch -> text
      _found -> :binary.replace(text, pattern, "[key]", [:global])
    end
  end

  @doc """
  The forms of `secret` a text may carry it in: as it is, `URI.encode_www_form/1`'s and
  `URI.encode/2`'s of the unreserved characters, each once.

      iex> MishkaAutomation.AI.Said.forms("sk/a b")
      ["sk/a b", "sk%2Fa+b", "sk%2Fa%20b"]
  """
  @spec forms(String.t()) :: [String.t()]
  def forms(secret) when is_binary(secret) and secret != "",
    do:
      Enum.uniq([
        secret,
        URI.encode_www_form(secret),
        URI.encode(secret, &URI.char_unreserved?/1)
      ])

  @doc "`forms/1` of `secret` as one compiled pattern, for `cut/2` to scan a text once."
  @spec pattern(String.t()) :: :binary.cp()
  def pattern(secret), do: secret |> forms() |> :binary.compile_pattern()

  defp retry_after(headers) when is_map(headers) or is_list(headers) do
    with [value | _rest] <- header(headers, "retry-after"),
         {seconds, _rest} when seconds > 0 <- Integer.parse(to_string(value)) do
      min(seconds, @hour)
    else
      _none -> nil
    end
  end

  defp retry_after(_headers), do: nil

  defp header(headers, name) do
    Enum.flat_map(headers, fn
      {key, values} when is_list(values) ->
        if String.downcase(to_string(key)) == name, do: values, else: []

      {key, value} ->
        if String.downcase(to_string(key)) == name, do: [value], else: []
    end)
  end
end
