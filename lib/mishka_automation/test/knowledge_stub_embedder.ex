# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.KnowledgeStubEmbedder do
  @moduledoc """
  An embedder for tests (`MishkaAutomation.Knowledge.Embedder`, key `test.stub`): no network,
  the same vector for the same text every time, and a "meaning" the test decides. Its setting
  `concepts` is a list of word lists; a text's vector has one number for each list (how many of
  its words the text holds) and one constant, so "money back" and "refund" are close when one
  list holds both, and a question that shares no word with a note still finds it.

      stub_embedder(site, [["refund", "money back", "reimburse"], ["shipping", "delivery"]])

  Its models are `concepts` and `concepts.v2` (the same vectors, for a change of model), sized
  by the concepts, at most 16 texts a call, and a price of one dollar a million tokens; a text
  costs a token a word.

  Its setting `delay_ms` (none unless named) makes every call take that long first, as a slow
  provider does, for a test of what waits on the provider (#252).

  A test scripts its next answers with `script/1` (`{:snooze, 5}`, `{:error, "Down."}`), each
  used once by the next call made in the test's process or in a job it runs inline, so a
  provider's "slow down" or failure is a line of the test.

  **Installing it.** It is installed on `"knowledge:embedders"` by `Hook`. Start it once in `test_helper.exs`, after
  the boot, so async tests share it:

      {:ok, _} = Supervisor.start_child(MishkaInstaller.Supervisor, MishkaAutomation.Test.KnowledgeStubEmbedder.Hook)
      :ok = MishkaCmsCore.Test.Installer.await([MishkaAutomation.Test.KnowledgeStubEmbedder.Hook])

  or plug it in for one sync test (`MishkaAutomation.Test.Case.plug_in/3`).
  """

  defmodule Settings do
    @moduledoc "The stub's settings: the lists of words that mean one thing, and how long a call takes."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :concepts, list(), derives: "validate(list, max_len=4096)"
      field :delay_ms, integer(), derives: "validate(integer, min_len=0, max_len=30000)"
    end
  end

  use MishkaAutomation.Knowledge.Embedder,
    key: "test.stub",
    label: "Test embedder",
    summary: "Embeds by lists of words a test decides, with no network.",
    settings: Settings

  @script {__MODULE__, :script}

  @impl true
  def models(%{settings: settings}) do
    size = length(concepts(settings)) + 1

    for id <- ["concepts", "concepts.v2"],
        do: %{id: id, label: id, dimensions: size, max_batch: 16, max_tokens: 512, price: 1.0}
  end

  @impl true
  def embed(texts, _ask, %{settings: settings}) do
    delayed(settings)

    case next() do
      nil ->
        lists = concepts(settings)
        tokens = Enum.reduce(texts, 0, &(length(String.split(&1)) + &2))

        {:ok,
         %{
           vectors: Enum.map(texts, &vector(&1, lists)),
           tokens: tokens,
           cost: tokens / 1_000_000
         }}

      scripted ->
        scripted
    end
  end

  @doc """
  The stub's next answers, used once each and in order by the calls made in this process (and the
  jobs it runs inline), before it embeds again.
  """
  @spec script([MishkaAutomation.Knowledge.Embedder.answer()]) :: :ok
  def script(answers) do
    Process.put(@script, (Process.get(@script) || []) ++ answers)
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

  @doc "The vector of `text` for the word lists `lists` (see the moduledoc)."
  @spec vector(String.t(), [[String.t()]]) :: [float()]
  def vector(text, lists) do
    text = String.downcase(text)

    Enum.map(lists, fn words ->
      :erlang.float(Enum.count(words, &String.contains?(text, String.downcase(&1))))
    end) ++
      [0.05]
  end

  # A slow provider: the wait itself is what the test measures, so it is a real one.
  defp delayed(%{"delay_ms" => ms}) when is_integer(ms) and ms > 0, do: Process.sleep(ms)
  defp delayed(_settings), do: :ok

  defp concepts(settings) do
    case Map.get(settings || %{}, "concepts") do
      lists when is_list(lists) -> Enum.filter(lists, &is_list/1)
      _none -> []
    end
  end

  defmodule Hook do
    @moduledoc "Installs `MishkaAutomation.Test.KnowledgeStubEmbedder` on `\"knowledge:embedders\"`."
    use MishkaInstaller.Event.Hook, event: "knowledge:embedders"

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Test.KnowledgeStubEmbedder]}}
  end
end
