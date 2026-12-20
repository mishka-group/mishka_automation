# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeStubReranker do
  @moduledoc """
  A reranker for tests (`MishkaAutomation.Knowledge.Reranker`, key `test.stub`): no network, the
  same order for the same question and documents every time, decided by words. Its model
  `prefer` puts first the documents that hold a word of its setting `prefer` (a list of words a
  test names), then the rest in the order it was handed; its model `reverse` answers the handed
  order backwards. So a test knows the order the reranker wins with before it searches.

      stub_reranker(site, prefer: ["fourteen"])

  `watch/0` sends the test the documents of each call (`{:reranked, documents}`), so a test sees
  what a reranker is handed. `script/1` makes its next calls in this process answer something else (`{:error, "Down."}`),
  each used once, so a reranker that is down is a line of the test.

  **Installing it.** `Hook` installs it on `"knowledge:rerankers"`; the suite starts it once in
  `test_helper.exs`, after the boot, as it does the stub embedder. A site uses it only once it
  picked it (`MishkaAutomation.Test.Knowledge.stub_reranker/2`), so every other search is as it
  was.
  """

  defmodule Settings do
    @moduledoc "The stub's settings: the words whose documents go first."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :prefer, list(String.t()), derives: "validate(list, max_len=100)"
    end
  end

  use MishkaAutomation.Knowledge.Reranker,
    key: "test.stub",
    label: "Test reranker",
    summary: "Orders the hits by words a test decides, with no network.",
    settings: Settings

  @script {__MODULE__, :script}
  @watch {__MODULE__, :watch}

  @impl true
  def models(_settings),
    do: [%{id: "prefer", label: "prefer"}, %{id: "reverse", label: "reverse"}]

  @impl true
  def rerank(_question, documents, %{model: model}, %{settings: settings}) do
    if Process.get(@watch), do: send(self(), {:reranked, documents})

    case next() do
      nil -> {:ok, ordered(model, documents, settings["prefer"] || [])}
      scripted -> scripted
    end
  end

  defp ordered("reverse", documents, _prefer) do
    documents
    |> Enum.with_index()
    |> Enum.reverse()
    |> Enum.map(fn {_document, index} -> %{index: index, score: nil} end)
  end

  defp ordered(_prefer_model, documents, prefer) do
    documents
    |> Enum.with_index()
    |> Enum.sort_by(fn {document, index} -> {not held?(document, prefer), index} end)
    |> Enum.map(fn {document, index} ->
      %{index: index, score: if(held?(document, prefer), do: 1.0, else: 0.0)}
    end)
  end

  defp held?(document, prefer) do
    text = String.downcase(document)
    Enum.any?(prefer, &String.contains?(text, String.downcase(&1)))
  end

  @doc "The stub's next answers, used once each and in order by the calls made in this process."
  @spec script([MishkaAutomation.Knowledge.Reranker.answer() | term()]) :: :ok
  def script(answers) do
    Process.put(@script, (Process.get(@script) || []) ++ answers)
    :ok
  end

  @doc "Sends the test `{:reranked, documents}` for each call made in this process from now on."
  @spec watch() :: :ok
  def watch do
    Process.put(@watch, true)
    :ok
  end

  defp next do
    case Process.get(@script) do
      [answer | rest] ->
        Process.put(@script, rest)
        answer

      _none ->
        nil
    end
  end

  defmodule Hook do
    @moduledoc "Installs `MishkaAutomation.Test.KnowledgeStubReranker` on `\"knowledge:rerankers\"`."
    use MishkaInstaller.Event.Hook, event: "knowledge:rerankers"

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.KnowledgeStubReranker]}}
  end
end
