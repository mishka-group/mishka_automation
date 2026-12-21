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

  The key is cut out of every sentence wherever the provider repeated it, as it is and
  URL-encoded (`without/2`, `cut/2`), and a sentence is at most 400 characters.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias ReqLLM.Error.API

  @slow_down [429, 503, 529]
  @refused [401, 403]
  @hour 3600

  @typedoc "What a failed call means for its caller."
  @type heard :: {:snooze, pos_integer()} | {:key_refused, String.t()} | {:error, String.t()}

  @doc """
  What `error` means (see the moduledoc). `opts`: `secret` (the key to cut out), `slow_down`
  (seconds to wait when the provider names none, 30 by default), `timeout` (the call's receive
  timeout in milliseconds, for "did not answer within") and `could_not` (a function of a reason
  answering the sentence for any other failure).
  """
  @spec heard(term(), keyword()) :: heard()
  def heard(%API.Stream{cause: %API.Request{} = cause}, opts), do: heard(cause, opts)

  def heard(%API.Request{status: status} = error, opts) when status in @slow_down,
    do: {:snooze, retry_after(error.headers) || Keyword.get(opts, :slow_down, 30)}

  def heard(%API.Request{status: status}, _opts) when status in @refused,
    do: {:key_refused, refused_key()}

  def heard(error, opts),
    do: {:error, error |> why(opts) |> without(opts[:secret])}

  @doc "The sentence of a provider that refused the key."
  @spec refused_key() :: String.t()
  def refused_key, do: gettext("The provider refused the key.")

  # The provider's own reason: its status and the message of its answer, else what kept it from
  # answering.
  defp why(%API.Request{status: status} = error, _opts) when is_integer(status),
    do:
      gettext("The provider answered {$status}: {$message}",
        status: status,
        message: said(error.response_body) || error.reason
      )

  defp why(%API.Request{cause: cause}, opts) when is_exception(cause), do: why(cause, opts)
  defp why(%API.Stream{cause: cause}, opts) when not is_nil(cause), do: why(cause, opts)
  defp why(:timeout, opts), do: late(opts)
  defp why(%{reason: :timeout}, opts), do: late(opts)
  defp why(%API.Timeout{}, opts), do: late(opts)

  defp why(error, opts) when is_exception(error),
    do: could_not(opts, Exception.message(error))

  defp why(error, opts), do: could_not(opts, inspect(error))

  defp could_not(opts, reason) do
    case Keyword.get(opts, :could_not) do
      words when is_function(words, 1) -> words.(reason)
      nil -> gettext("The provider could not answer: {$why}", why: reason)
    end
  end

  defp late(opts),
    do:
      gettext("The provider did not answer within {$seconds} seconds.",
        seconds: div(Keyword.get(opts, :timeout, 30_000), 1000)
      )

  @doc """
  The message of a provider's error answer: the `error.message` of OpenAI's and Anthropic's
  shape, a plain `error` or `message`, or the first of a list; nil when it has none.
  """
  @spec said(term()) :: String.t() | nil
  def said(%{"error" => %{"message" => message}}) when is_binary(message), do: message
  def said(%{"error" => message}) when is_binary(message), do: message
  def said(%{"message" => message}) when is_binary(message), do: message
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
  string or a form carries it).

      iex> MishkaAutomation.AI.Said.cut("key=sk%2Fa%2Bb and sk/a+b", "sk/a+b")
      "key=[key] and [key]"
  """
  @spec cut(String.t(), String.t() | nil) :: String.t()
  def cut(text, secret) when is_binary(secret) and secret != "",
    do:
      String.replace(
        text,
        Enum.uniq([
          secret,
          URI.encode_www_form(secret),
          URI.encode(secret, &URI.char_unreserved?/1)
        ]),
        "[key]"
      )

  def cut(text, _secret), do: text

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
