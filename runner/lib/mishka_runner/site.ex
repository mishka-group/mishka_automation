# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaRunner.Site do
  @moduledoc """
  The calls this program makes, each a POST of JSON to `/automation/runner/…` of its site.
  A redirect is never followed, since it would carry the machine's key to another address.

  | Call | Answers |
  |---|---|
  | `pair/3` | the machine and its key for a code that works once |
  | `poll/3` | work and orders; the call is also the heartbeat |
  | `report/3` | orders, for the lines and the end of a task, or a push that failed |
  | `patch/4` | the bytes of what an agent handed in |
  | `checked/3` | orders, for the results of the checks |

  `{:error, :unpaired}` means the key works no more. `{:error, sentence}` is anything else, and the
  call may be made again.
  """

  @type failure :: :unpaired | String.t()

  @doc "Exchanges `code` for the machine's own key."
  @spec pair(String.t(), map(), keyword()) :: {:ok, map()} | {:error, :not_valid | String.t()}
  def pair(site, body, http) do
    case post(site, "pair", body, [], http) do
      {:ok, 200, %{} = answer} -> {:ok, answer}
      {:ok, 404, _body} -> {:error, :not_valid}
      other -> failed(other)
    end
  end

  @doc "The heartbeat."
  @spec poll(MishkaRunner.Pairing.t(), map(), keyword()) :: {:ok, map()} | {:error, failure()}
  def poll(pairing, body, http), do: with_key(pairing, "poll", body, http)

  @doc "Sends one report of one try of one task."
  @spec report(MishkaRunner.Pairing.t(), map(), keyword()) :: {:ok, map()} | {:error, failure()}
  def report(pairing, body, http), do: with_key(pairing, "report", body, http)

  @doc "Sends all that is known of one round of checks."
  @spec checked(MishkaRunner.Pairing.t(), map(), keyword()) :: {:ok, map()} | {:error, failure()}
  def checked(pairing, body, http), do: with_key(pairing, "checked", body, http)

  @doc "What was handed in for the round `asks` names, which must be of exactly `bytes` bytes."
  @spec patch(MishkaRunner.Pairing.t(), map(), pos_integer(), keyword()) ::
          {:ok, binary()} | {:error, String.t()}
  def patch(%{site: site, key: key}, asks, bytes, http) do
    into = fn {:data, data}, {request, response} ->
      sofar = response.body <> data
      go_on = if byte_size(sofar) > bytes, do: :halt, else: :cont
      {go_on, {request, %{response | body: sofar}}}
    end

    case post(site, "patch", asks, [auth: {:bearer, key}, into: into], http) do
      {:ok, 200, patch} when byte_size(patch) == bytes -> {:ok, patch}
      {:ok, 200, _other} -> {:error, "What came is not as long as what was handed in."}
      {:ok, status, _body} -> {:error, "The site did not give what was handed in: #{status}."}
      {:error, _reason} = failure -> failed(failure)
    end
  end

  @doc "How long to wait before a call that failed is made again: twice the last `wait`, up to five minutes."
  @spec longer(non_neg_integer() | nil, non_neg_integer()) :: non_neg_integer()
  def longer(wait, least), do: min(max((wait || 0) * 2, least), :timer.minutes(5))

  defp with_key(%{site: site, key: key}, call, body, http) do
    case post(site, call, body, [auth: {:bearer, key}], http) do
      {:ok, 200, %{} = answer} -> {:ok, answer}
      {:ok, 401, _body} -> {:error, :unpaired}
      other -> failed(other)
    end
  end

  defp failed({:ok, status, _body}), do: {:error, "The site answered #{status}."}
  defp failed({:error, reason}), do: {:error, "The site did not answer: #{reason}."}

  defp post(site, call, body, extra, http) do
    [url: "#{site}/automation/runner/#{call}", json: body, redirect: false, retry: false]
    |> Keyword.merge(receive_timeout: 20_000)
    |> Keyword.merge(extra)
    |> Keyword.merge(http)
    |> Req.post()
    |> case do
      {:ok, %{status: status, body: body}} -> {:ok, status, body}
      {:error, error} -> {:error, Exception.message(error)}
    end
  end
end
