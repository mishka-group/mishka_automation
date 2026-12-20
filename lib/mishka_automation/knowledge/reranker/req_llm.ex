# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Reranker.ReqLlm do
  @moduledoc """
  The core reranker `req_llm`: `ReqLLM.rerank/2` with the key of a site connection, for every
  model ReqLLM reranks with (Cohere's `rerank-*` and the providers whose models say `rerank` in
  `llm_db`). Its models come from `llm_db` (`models/1`), so none is typed here. It is off until a
  site picks one of them (`MishkaAutomation.Knowledge.Reranker.pick/3`).

  Its one setting is `connection`, the name of the site's connection whose secret is the
  provider's key (`MishkaAutomation.Resources.Actions.Sign.for_model/2`, opened for the one call
  and kept nowhere), sent only to the connection's address when it has one (checked as a step's
  is, `MishkaAutomation.StepType.Net`), else to the provider's own. No retry inside the call
  (`max_retries: 0`): a reranker that does not answer at once leaves the fused order.

  `config :mishka_automation, MishkaAutomation.Knowledge.Reranker.ReqLlm, req_http_options: [...]`
  is merged into every call: the suite sends them to `Req.Test`.
  """

  defmodule Settings do
    @moduledoc "What the `req_llm` reranker keeps: the name of the connection that holds the key."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :connection, String.t(),
        derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])"
    end
  end

  use MishkaAutomation.Knowledge.Reranker,
    key: "req_llm",
    label: "A model provider",
    summary: "Orders the best hits with a provider's rerank model, with a site connection's key.",
    settings: Settings

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @impl true
  def models(_settings) do
    providers = MapSet.new(ReqLLM.Providers.list())

    LLMDB.models()
    |> Enum.filter(&(&1.provider in providers and reranks?(&1)))
    |> Enum.map(&%{id: LLMDB.Model.spec(&1), label: &1.name || &1.id})
    |> Enum.sort_by(& &1.id)
  end

  defp reranks?(%{provider: :cohere, id: id}) when is_binary(id),
    do: String.contains?(id, "rerank")

  defp reranks?(%{capabilities: %{rerank: rerank}}), do: rerank == true or is_map(rerank)
  defp reranks?(_model), do: false

  @impl true
  def rerank(question, documents, %{model: model}, %{site_id: site_id, settings: settings}) do
    with {:ok, auth} <- auth(site_id, settings["connection"]),
         {:ok, %{results: results}} <-
           ReqLLM.rerank(model, auth ++ [query: question, documents: documents] ++ options()) do
      {:ok, Enum.map(results, &%{index: &1.index, score: &1[:relevance_score]})}
    else
      {:error, %ReqLLM.Error.API.Request{status: status}} when status in [401, 403] ->
        {:error, gettext("The provider refused the key.")}

      {:error, sentence} when is_binary(sentence) ->
        {:error, sentence}

      {:error, _error} ->
        {:error, gettext("The provider could not rerank these hits.")}
    end
  end

  defp auth(_site_id, nil),
    do: {:error, gettext("Pick the connection that holds the provider's key.")}

  defp auth(site_id, name) do
    with {:ok, %{connection: connection, secret: secret}} <- Sign.for_model(site_id, name),
         {:ok, base} <- base(connection) do
      {:ok, [api_key: secret] ++ base}
    end
  end

  defp base(%{base_url: url}) when is_binary(url) and url != "" do
    case Net.check_address(url) do
      :ok -> {:ok, [base_url: url]}
      {:error, sentence} -> {:error, sentence}
    end
  end

  defp base(_connection), do: {:ok, []}

  defp options do
    env = Application.get_env(:mishka_automation, __MODULE__, [])
    [max_retries: 0, req_http_options: Keyword.get(env, :req_http_options, [])]
  end
end
