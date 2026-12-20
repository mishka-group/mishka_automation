# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Embedder.ReqLlm do
  @moduledoc """
  The core embedder `req_llm`: `ReqLLM.embed/3` with the key of a site connection, for every
  provider ReqLLM embeds with (OpenAI, Google, Mistral, Bedrock, Azure, OpenRouter and more).
  Its models, their sizes and their prices come from `llm_db` (`models/1`), so no price is typed
  here; tokens and cost come back with each answer (`return_usage: true`). A provider that counts
  no tokens for embeddings (Google's Gemini API) answers 0 tokens and no cost, and Knowledge counts
  the batch's pieces instead (`MishkaAutomation.Knowledge.Embedding`).

  Its one setting is `connection`, the name of the site's connection whose secret is the
  provider's key (`MishkaAutomation.Resources.Actions.Sign.for_model/2`, opened for the one call
  and kept nowhere). The key goes only where the connection says: to its address when it has
  one (a proxy, an Azure resource, a local server), else to the provider's own.

  **A local model** is the same embedder: a model id of a local provider (`ollama:<name>`,
  `lmstudio:<name>`, `vllm:<name>`), with a connection whose address is the server's
  (`http://gpu-box:11434/v1`), or none on a host that allows private hosts, for the address the
  host set for that provider (`config :req_llm, :ollama, base_url: ...`). Its size is learned from its first answer. An
  address inside the network is refused as a step's is (`MishkaAutomation.StepType.Net`) unless
  the host allows private hosts (`config :mishka_automation, allow_private_hosts: true`), and
  nothing runs inside the CMS node.

  `purpose` is sent where the provider has a word for it (Google's `task_type`); a provider's
  "slow down" (429, 503 or 529) snoozes the batch for `slow_down_seconds` (30 unless the app env
  names another), with no retry inside the call (`max_retries: 0`), so a batch never holds its
  job's lock while it waits: the embed job retries. A provider that answers nothing within
  `receive_timeout` (30 seconds unless the app env names another) fails the call. Its cost is the
  tokens the provider counted at the model's price in `llm_db` (ReqLLM's own `total_cost` rounds a
  small batch to 0).

  Any other refusal is a sentence with the provider's own reason: its HTTP status and the message
  of its answer ("The provider answered 400: API key not valid."), or what kept it from answering.
  The key is cut out of it wherever the provider repeated it.

      config :mishka_automation, MishkaAutomation.Knowledge.Embedder.ReqLlm,
        slow_down_seconds: 30,
        receive_timeout: 30_000,
        req_http_options: []

  `req_http_options` is merged into every call: the suite sends them to `Req.Test`.
  """

  defmodule Settings do
    @moduledoc "What the `req_llm` embedder keeps: the name of the connection that holds the key."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :connection, String.t(),
        derives: "sanitize(trim) validate(optional=[string, not_empty, max_len=80])"
    end
  end

  use MishkaAutomation.Knowledge.Embedder,
    key: "req_llm",
    label: "A model provider",
    summary:
      "Embeds through a provider's API or a local model server, with a site connection's key.",
    settings: Settings

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Actions.Sign
  alias MishkaAutomation.StepType.Net

  @local ~w(ollama lmstudio vllm)
  @purposes %{document: "RETRIEVAL_DOCUMENT", query: "RETRIEVAL_QUERY"}
  @task_type ~w(google google_vertex)

  @impl true
  def models(_settings) do
    providers = MapSet.new(ReqLLM.Providers.list())

    LLMDB.models()
    |> Enum.filter(&(&1.provider in providers and embeds?(&1)))
    |> Enum.map(&model/1)
    |> Enum.sort_by(& &1.id)
  end

  @impl true
  def model(_settings, id) when is_binary(id) do
    case String.split(id, ":", parts: 2) do
      [provider, name] when provider in @local and name != "" ->
        {:ok, %{id: id, label: name, dimensions: nil, max_batch: 32, max_tokens: 512, price: 0}}

      _catalog ->
        with {:ok, found} <- LLMDB.model(id),
             true <- embeds?(found) do
          {:ok, model(found)}
        else
          _not_embedding -> :error
        end
    end
  end

  def model(_settings, _id), do: :error

  defp embeds?(%{capabilities: %{embeddings: embeddings}}),
    do: embeddings == true or is_map(embeddings)

  defp embeds?(_model), do: false

  defp model(found) do
    embeddings = if is_map(found.capabilities.embeddings), do: found.capabilities.embeddings

    %{
      id: LLMDB.Model.spec(found),
      label: found.name || found.id,
      dimensions: embeddings && embeddings[:default_dimensions],
      max_batch: 64,
      max_tokens: (found.limits && found.limits[:context]) || 512,
      price: found.cost && found.cost[:input]
    }
  end

  @impl true
  def embed(texts, %{model: id, purpose: purpose}, %{site_id: site_id, settings: settings}) do
    [provider | _name] = String.split(id, ":", parts: 2)

    case auth(site_id, settings["connection"], provider) do
      {:ok, auth} ->
        id
        |> spec(provider)
        |> ReqLLM.embed(texts, options(auth, provider, purpose))
        |> answered(id, auth[:api_key])

      {:error, _why, sentence} ->
        {:error, sentence}

      {:error, sentence} ->
        {:error, sentence}
    end
  end

  defp answered({:ok, %{embedding: vectors, usage: usage}}, id, _secret) do
    case usage[:input_tokens] do
      tokens when is_integer(tokens) and tokens > 0 ->
        {:ok, %{vectors: vectors, tokens: tokens, cost: cost(id, tokens)}}

      _uncounted ->
        {:ok, %{vectors: vectors, tokens: 0, cost: nil}}
    end
  end

  defp answered({:error, %ReqLLM.Error.API.Request{status: status}}, _id, _secret)
       when status in [429, 503, 529],
       do: {:snooze, slow_down_seconds()}

  defp answered({:error, %ReqLLM.Error.API.Request{status: status}}, _id, _secret)
       when status in [401, 403],
       do: {:error, gettext("The provider refused the key.")}

  defp answered({:error, error}, _id, secret), do: {:error, error |> why() |> without(secret)}

  # The provider's own reason: its status and the message of its answer, else what kept it from
  # answering.
  defp why(%ReqLLM.Error.API.Request{status: status} = error) when is_integer(status),
    do:
      gettext("The provider answered {$status}: {$message}",
        status: status,
        message: said(error.response_body) || error.reason
      )

  defp why(%ReqLLM.Error.API.Request{cause: cause}) when is_exception(cause), do: why(cause)

  defp why(%{reason: :timeout}), do: late()
  defp why(%ReqLLM.Error.API.Timeout{}), do: late()

  defp why(error) when is_exception(error),
    do: gettext("The provider could not embed these texts: {$why}", why: Exception.message(error))

  defp why(error),
    do: gettext("The provider could not embed these texts: {$why}", why: inspect(error))

  defp late,
    do:
      gettext("The provider did not answer within {$seconds} seconds.",
        seconds: div(receive_timeout(), 1000)
      )

  defp said(%{"error" => %{"message" => message}}) when is_binary(message), do: message
  defp said(%{"error" => message}) when is_binary(message), do: message
  defp said(%{"message" => message}) when is_binary(message), do: message
  defp said([first | _rest]), do: said(first)
  defp said(_body), do: nil

  defp without(sentence, secret) when is_binary(secret) and secret != "",
    do: sentence |> String.replace(secret, "[key]") |> String.slice(0, 400)

  defp without(sentence, _secret), do: String.slice(sentence, 0, 400)

  # ReqLLM rounds a small batch's `total_cost` to 0.0, so the cost is the tokens at the model's
  # price in llm_db; nil when llm_db has no price (a local model's is 0).
  defp cost(id, tokens) do
    case model(nil, id) do
      {:ok, %{price: price}} when is_number(price) -> tokens * price / 1_000_000
      _unknown -> nil
    end
  end

  @doc "How long a batch waits after the provider asked to slow down, in seconds."
  @spec slow_down_seconds() :: pos_integer()
  def slow_down_seconds,
    do: Keyword.get(env(), :slow_down_seconds, 30)

  @doc "How long a call waits for the provider's answer, in milliseconds."
  @spec receive_timeout() :: pos_integer()
  def receive_timeout, do: Keyword.get(env(), :receive_timeout, 30_000)

  defp env, do: Application.get_env(:mishka_automation, __MODULE__, [])

  defp auth(_site_id, nil, provider) when provider in @local do
    case Application.get_env(:mishka_automation, :allow_private_hosts, false) do
      true -> {:ok, []}
      false -> {:error, gettext("A local model needs a connection with its server's address.")}
    end
  end

  defp auth(_site_id, nil, _provider),
    do: {:error, gettext("Pick the connection that holds the provider's key.")}

  defp auth(site_id, name, _provider) do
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

  defp spec(id, provider) when provider in @local do
    [_provider, name] = String.split(id, ":", parts: 2)
    %{provider: String.to_existing_atom(provider), id: name, capabilities: %{embeddings: true}}
  end

  defp spec(id, _provider), do: id

  defp options(auth, provider, purpose) do
    auth ++
      [
        return_usage: true,
        req_http_options:
          [max_retries: 0, receive_timeout: receive_timeout()] ++
            Keyword.get(env(), :req_http_options, [])
      ] ++
      purpose(provider, purpose)
  end

  defp purpose(provider, purpose) when provider in @task_type,
    do: [provider_options: [task_type: @purposes[purpose]]]

  defp purpose(_provider, _purpose), do: []
end
