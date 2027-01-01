# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.KeyCheck do
  @moduledoc """
  Checks a key before it is sealed, on `"automation:models:key_check"`
  (`MishkaAutomation.Events.model_key_check/0`), which the Provider page's key window fires
  (`MishkaAutomation.Settings.ProviderKeys`) with `%{kind:, wire:, base_url:, headers:, key:,
  checked: nil}`: one call that lists the provider's models, signed with the typed key, at the
  address the key is for. An address with no key (`key` nil: a model on a server of the site's) is
  asked the same way, unsigned. It answers `checked:`

    * `:ok`: the provider did not refuse the key. A list of models (2xx), no list at that path
      (404, 405) and a slow down (429) all say so; with no list there it answers `listed?: false`
      too;
    * `{:refused, sentence}`: the provider refused the key, or asks for one (401, 403);
    * `{:error, sentence}`: the address may not be reached, or the provider did not answer, or
      answered another error.

  The listing call is the wire's: `GET <base>/v1/models` with `x-api-key` on the Anthropic wire,
  `GET <base>/v1beta/models` with `x-goog-api-key` for Gemini, `GET <base>/models` with a bearer
  key on the OpenAI wires. The kind's own address (`base_url` nil) is its plugin's; an address a
  person typed is checked first, and the call connects to the address that was checked
  (`MishkaAutomation.AI.Auth.address/1`). The row's extra headers
  and the user agent go with it (`MishkaAutomation.AI.Provider.headers/3`).

  The key is cut out of every log line while the call runs (`MishkaAutomation.AI.Auth.unlogged/2`)
  and out of the sentence (`MishkaAutomation.AI.Said.without/2`). The call is not retried, follows
  no redirect and waits at most 10 seconds. `list/5` is that call alone, for whoever reads the list
  itself (`MishkaAutomation.AI.OnProvider.listed/2`). A host's `config :mishka_automation, #{inspect(__MODULE__)},
  req_options: [...]` is merged into its Req options; the suite sends it to a `Req.Test` stub of
  this module's name.

  ## Telemetry

    * `[:mishka_cms, :automation_ai, :key_check]` span (`:start`, `:stop`, `:exception`), metadata
      `kind`; `:stop` adds `outcome` (`:ok`, `:refused` or `:error`). Never the key or the address.
  """

  use MishkaInstaller.Event.Hook, event: "automation:models:key_check", initial: %{priority: 50}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.{Auth, Provider, Said}
  alias MishkaAutomation.Plugins

  @event [:mishka_cms, :automation_ai, :key_check]
  @timeout 10_000
  @no_list [404, 405]
  @refused [401, 403]

  @doc "The span this hook emits around the listing call."
  @spec event() :: [atom()]
  def event, do: @event

  @impl true
  def call(%{key: key, kind: kind, checked: nil} = data)
      when (is_binary(key) and key != "") or is_binary(data.base_url) do
    checked =
      :telemetry.span(@event, %{kind: kind}, fn ->
        checked = checked(data)
        {checked, %{kind: kind, outcome: outcome(checked)}}
      end)

    {:reply, answered(data, checked)}
  end

  def call(data), do: {:reply, data}

  defp answered(data, :unlisted), do: Map.merge(data, %{checked: :ok, listed?: false})
  defp answered(data, checked), do: %{data | checked: checked}

  defp checked(%{kind: kind, key: key} = data) do
    with {:ok, module} <- Provider.fetch(kind),
         %{wire: wire, base_url: own} = Plugins.values(module),
         {:ok, base} <- address(data[:base_url], own) do
      row = %{
        kind: kind,
        base_url: base[:base_url],
        wire: data[:wire] || wire,
        headers: data[:headers]
      }

      {waited, answer} = Auth.timed(key, fn -> list(module, row, key, base) end)
      heard(answer, key, waited)
    else
      :error -> :ok
      {:error, sentence} -> {:error, sentence}
    end
  end

  # A typed address is checked; the kind's own is its plugin's.
  defp address(typed, own) when typed in [nil, own], do: {:ok, [base_url: own]}
  defp address(typed, _own), do: Auth.address(typed)

  @doc """
  The one listing call: the models of the provider row `row` (`kind`, `wire`, `base_url` and
  `headers`) of the kind `module`, signed with `key` (nil: unsigned), at `checked`, the address
  `MishkaAutomation.AI.Auth.address/1` passed. `:unchecked` with no address. It waits at most
  `timeout` milliseconds.
  """
  @spec list(module(), map(), String.t() | nil, keyword(), pos_integer()) ::
          {:ok, Req.Response.t()} | {:error, Exception.t()} | :unchecked
  def list(module, row, key, checked, timeout \\ @timeout)

  def list(_module, %{base_url: nil}, _key, _checked, _timeout), do: :unchecked

  def list(module, %{wire: wire, base_url: base} = row, key, checked, timeout) do
    options =
      Keyword.merge(
        [
          url: path(wire, String.trim_trailing(base, "/")),
          headers: Provider.headers(module, row, %{}) ++ signed(wire, key),
          retry: false,
          redirect: false,
          receive_timeout: timeout
        ],
        req_options()
      )

    checked |> Auth.options(options) |> Keyword.fetch!(:req_http_options) |> Req.get()
  end

  defp path(:anthropic, base), do: base <> "/v1/models"
  defp path(:google, base), do: base <> "/v1beta/models"
  defp path(_openai, base), do: base <> "/models"

  defp signed(_wire, none) when none in [nil, ""], do: []
  defp signed(:anthropic, key), do: [{"x-api-key", key}, {"anthropic-version", "2023-06-01"}]
  defp signed(:google, key), do: [{"x-goog-api-key", key}]
  defp signed(_openai, key), do: [{"authorization", "Bearer " <> key}]

  defp req_options,
    do: :mishka_automation |> Application.get_env(__MODULE__, []) |> Keyword.get(:req_options, [])

  # A provider that did not answer is told in the words of a model call.
  defp heard({:error, error}, key, waited),
    do: Said.heard(error, secret: key, timeout: @timeout, waited: waited)

  defp heard(answer, key, _waited), do: heard(answer, key)

  defp heard(:unchecked, _key), do: :ok
  defp heard({:ok, %Req.Response{status: status}}, _key) when status in 200..299, do: :ok
  defp heard({:ok, %Req.Response{status: status}}, _key) when status in @no_list, do: :unlisted
  defp heard({:ok, %Req.Response{status: 429}}, _key), do: :ok

  defp heard({:ok, %Req.Response{status: status}}, nil) when status in @refused,
    do: {:refused, gettext("This address asks for a key. Paste its key, then save it again.")}

  defp heard({:ok, %Req.Response{status: status}}, _key) when status in @refused,
    do: {:refused, Said.refused_key()}

  defp heard({:ok, %Req.Response{status: status, body: body}}, key) do
    sentence =
      gettext("The provider answered {$status}: {$message}",
        status: status,
        message: Said.said(body) || gettext("no reason given")
      )

    {:error, Said.without(sentence, key)}
  end

  defp outcome(taken) when taken in [:ok, :unlisted], do: :ok
  defp outcome({:refused, _sentence}), do: :refused
  defp outcome({:error, _sentence}), do: :error
end
