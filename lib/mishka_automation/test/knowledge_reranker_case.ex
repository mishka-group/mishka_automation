# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeRerankerCase do
  @moduledoc """
  The contract of a reranker (`MishkaAutomation.Knowledge.Reranker`) as one `use` line in a
  developer's own suite:

      defmodule MyExtension.RerankerTest do
        use MishkaAutomation.Test.KnowledgeRerankerCase,
          module: MyExtension.Knowledge.Reranker,
          model: "rank-v1",
          settings: %{"connection" => "rank-key"}
      end

  It checks the module names itself and lists its models with an `id` each, `model` among them;
  then hands it three documents and a question: it answers `{:ok, ranked}`, each place one of
  the three and none twice, or `{:error, sentence}`; and through Knowledge (`order/4`), every
  place comes back exactly once whatever it answered, so a search never loses or doubles a hit.
  A reranker that calls a service is pointed at a stand-in first (`Req.Test`, as the core's
  `req_llm` reranker's tests do); `model` and `settings` are what the call is handed.

  For the whole path, with a site that picked it, `MishkaAutomation.Test.Knowledge.stub_reranker/2`
  and the stub `MishkaAutomation.Test.KnowledgeStubReranker` show how: the order a reranker gives
  is the order of the hits, and a failed call keeps the fused order.
  """

  use ExUnit.CaseTemplate

  import ExUnit.Assertions

  alias MishkaAutomation.Knowledge.Reranker

  @documents [
    "Refunds take fourteen days from the day the desk hears of them.",
    "Shipping takes three days inside the country.",
    "The desk signs a refund under one hundred; the owner signs the rest."
  ]

  using opts do
    module = Keyword.fetch!(opts, :module)
    model = Keyword.fetch!(opts, :model)
    settings = Keyword.get(opts, :settings, Macro.escape(%{}))

    quote do
      @reranker unquote(module)

      test "#{inspect(@reranker)} names itself and offers its model" do
        unquote(__MODULE__).assert_named(@reranker, unquote(model), unquote(settings))
      end

      test "#{inspect(@reranker)} answers each document at most once, by its place" do
        unquote(__MODULE__).assert_ranks(@reranker, unquote(model), unquote(settings))
      end
    end
  end

  @doc "Asserts `module` names itself and offers `model` with `settings`."
  @spec assert_named(module(), String.t(), map()) :: :ok
  def assert_named(module, model, settings) do
    info = module.info()
    assert is_binary(info.key) and is_binary(info.label) and is_binary(info.summary)

    models = module.models(%{site_id: nil, settings: settings})
    assert is_list(models) and Enum.all?(models, &is_binary(&1[:id])), "every model has an id"

    assert {:ok, %{id: ^model}} =
             Reranker.model(module, %{site_id: nil, settings: settings}, model),
           "#{inspect(module)} does not offer the model #{model}"

    :ok
  end

  @doc """
  Asserts `module` ranks three documents by their places, and that Knowledge's `order/4` answers
  each place once (see the moduledoc). Answers the places in its order.
  """
  @spec assert_ranks(module(), String.t(), map()) :: [non_neg_integer()]
  def assert_ranks(module, model, settings) do
    site_id = Ecto.UUID.generate()
    context = %{site_id: site_id, settings: settings}

    case module.rerank("how long does a refund take", @documents, %{model: model}, context) do
      {:ok, ranked} ->
        places = Enum.map(ranked, & &1.index)
        assert Enum.all?(places, &(&1 in 0..2)), "a place is not one of the three documents"
        assert Enum.uniq(places) == places, "a document is ranked twice"

      {:error, sentence} ->
        assert String.Chars.impl_for(sentence), "a failure says why"
    end

    picked = %{module: module, key: module.info().key, model: model, settings: settings}

    {places, _outcome} =
      Reranker.order(picked, "how long does a refund take", @documents, site_id)

    assert Enum.sort(places) == [0, 1, 2], "Knowledge lost or doubled a hit"
    places
  end
end
