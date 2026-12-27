# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.WorstCase do
  @moduledoc """
  The most a model call may cost, in US dollars, worked out before it is sent and with no query:
  what the budget gate (`MishkaAutomation.AI.Hooks.BudgetGate`) holds for it.

    * its prompt, a token for every four bytes of its system prompt, its messages and its tools'
      definitions, at the model's input price, or at its cache-write price when that is
      higher (a call with the prompt cache writes its prompt at it);
    * its `max_tokens` at the model's output price, with the room a model that thinks gets
      (`MishkaAutomation.AI.Provider.most_tokens/4`, as the call sends it); with none, the model's
      own output limit in `llm_db`, which ReqLLM sends by default, else 1024 on the Messages wire
      (ReqLLM's own default there) and 4096 on the others (ReqLLM's fallback for a model it does
      not know);
    * the same again at the prices of the dearest model the provider may ask itself when this one
      refuses (`server_fallback`, `c:MishkaAutomation.AI.Provider.server_fallback/1`): both
      attempts of such a call are billed.

  An embed or a rerank (`MishkaAutomation.AI.OnProvider`, `kind` `:embed` or `:rerank`) is its
  texts at the model's input price and nothing else. A recording (`:transcribe`) is the most
  seconds it may hold at its price for a minute.

  The prices are the model row's, else `llm_db`'s for the model the call sends
  (`MishkaAutomation.Spend.listing/1`, as the call's own cost reads them). A model with no price
  anywhere counts as zero, as its usage row does.
  """

  alias MishkaAutomation.AI.Provider
  alias MishkaAutomation.{ModelProvider, Plugins, Spend}
  alias MishkaAutomation.Spend.Gate

  @doc """
  The worst case of the call `data` describes, as `"automation:ai:before_call"` hands it: its
  `request`, `provider`, `model`, `effort` and `server_fallback`. `more` bytes of the prompt are not
  known yet (a page not read, an answer of a step before it), and such a prompt is no longer than the
  model takes when that is known.
  """
  @spec of(map(), non_neg_integer()) :: Decimal.t()
  def of(data, more \\ 0)

  def of(%{kind: kind, request: request, model: model}, _more) when kind in [:embed, :rerank] do
    request.messages
    |> Enum.sum_by(&byte_size(&1.content))
    |> Gate.tokens()
    |> Gate.worst(0, %{input: model.price_in, output: nil, cache_write: nil})
  end

  def of(%{kind: :transcribe, request: %{seconds: seconds}} = data, _more),
    do: seconds |> Decimal.new() |> Decimal.mult(data[:price_minute] || 0) |> Decimal.div(60)

  def of(%{request: request, provider: provider, model: model} = data, more) do
    %{cost: cost, limits: limits} = provider |> spec(model) |> Spend.listing()

    most =
      Provider.most_tokens(
        request.max_tokens,
        abilities(provider, model),
        data[:effort],
        provider.wire
      )

    prices = %{
      input: model.price_in || cost[:input],
      output: model.price_out || cost[:output],
      cache_write: model.price_cache_write || cost[:cache_write]
    }

    out = out(most, limits, provider.wire)

    tokens =
      [request.system | Enum.map(request.messages || [], & &1.content)]
      |> Kernel.++(Enum.flat_map(request.context || [], &said/1))
      |> Enum.reduce(0, &(byte_size(&1 || "") + &2))
      |> Kernel.+(tools_bytes(request.tools, provider.wire))
      |> Kernel.+(pictures_bytes(request.messages || []))
      |> Kernel.+(more)
      |> Gate.tokens()
      |> within(more, limits)

    data
    |> Map.get(:server_fallback, [])
    |> Enum.map(fn id -> Gate.worst(tokens, out, listed(id)) end)
    |> Enum.reduce(Decimal.new(0), &Decimal.max/2)
    |> Decimal.add(Gate.worst(tokens, out, prices))
  end

  @doc """
  Whether a price is known for `model` of `provider`: its row's, `llm_db`'s, or none to pay on a server
  the site runs. No query. What `of/2` says of a model without one is zero, which nobody may read as
  free.
  """
  @spec priced?(map(), map()) :: boolean()
  def priced?(provider, model) do
    not is_nil(model.price_in) or not is_nil(model.price_out) or own_server?(provider) or
      is_number(Spend.listing(spec(provider, model)).cost[:input])
  end

  defp own_server?(provider) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} -> Plugins.values(plugin).needs == :address
      :error -> false
    end
  end

  # A picture of 1,920 pixels across is at most 5,000 tokens at any provider, whatever its bytes are.
  @picture_bytes 20_000

  defp pictures_bytes(messages),
    do: Enum.sum_by(messages, &(length(Map.get(&1, :pictures) || []) * @picture_bytes))

  defp within(tokens, more, %{context: context}) when more > 0 and is_integer(context),
    do: min(tokens, context)

  defp within(tokens, _more, _limits), do: tokens

  defp listed(id) do
    %{cost: cost} = id |> Provider.messages_spec() |> Spend.listing()
    Map.merge(%{input: nil, output: nil, cache_write: nil}, cost)
  end

  defp abilities(provider, model) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} ->
        Provider.model_abilities(plugin, ModelProvider.as_map(provider), model.model_id)

      :error ->
        %{}
    end
  end

  # The model the call sends, as its provider plugin names it (no query); none when no plugin
  # answers for the provider, and the call then fails before it is sent.
  defp spec(provider, model) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} -> plugin.spec(ModelProvider.as_map(provider), model.model_id)
      :error -> nil
    end
  end

  # The words of one message of a conversation (an agent's turn): its text parts, and the
  # arguments of its tool calls.
  defp said(%{content: content} = message) do
    texts = for %{text: text} when is_binary(text) <- List.wrap(content), do: text
    calls = for call <- List.wrap(Map.get(message, :tool_calls)), do: arguments(call)
    texts ++ calls
  end

  defp said(_message), do: []

  defp arguments(%{function: %{arguments: arguments}}) when is_binary(arguments), do: arguments
  defp arguments(%{arguments: arguments}) when is_binary(arguments), do: arguments
  defp arguments(_call), do: ""

  defp tools_bytes(tools, wire),
    do: Enum.reduce(tools || [], 0, &(byte_size(tool_json(&1, wire)) + &2))

  defp tool_json(%ReqLLM.Tool{} = tool, :anthropic),
    do: tool |> ReqLLM.Tool.to_schema(:anthropic) |> JSON.encode!()

  defp tool_json(%ReqLLM.Tool{} = tool, _wire),
    do: tool |> ReqLLM.Tool.to_schema(:openai) |> JSON.encode!()

  defp tool_json(tool, _wire), do: inspect(tool, limit: :infinity, printable_limit: :infinity)

  defp out(max_tokens, _limits, _wire) when is_integer(max_tokens), do: max_tokens
  defp out(nil, %{output: limit}, _wire) when is_integer(limit) and limit > 0, do: limit
  defp out(nil, _limits, :anthropic), do: 1024
  defp out(nil, _limits, _wire), do: 4096
end
