# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.HelpersTest do
  @moduledoc """
  A service's call made beside a process that may hold only so much memory: a memory run searches
  with an embedder and a reranker that each build far more than the run may hold, and has its answer.
  """
  # The plugins and the settings cache are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.Memory, only: [gate_heard: 0, plan!: 3]

  alias MishkaAutomation.Knowledge.Helpers
  alias MishkaAutomation.Memory
  alias MishkaCmsCore.Settings

  doctest Helpers

  # A list of 40 MB, more than twice what a memory run may hold (16 MB).
  defmodule Heavy do
    @moduledoc "Builds 40 MB in the calling process and answers a small number of it."
    def build, do: 1..2_500_000 |> Enum.to_list() |> List.last()
  end

  defmodule Embedder do
    @moduledoc "An embedder that builds `Heavy` for a question, or waits when the test says so."
    use MishkaAutomation.Knowledge.Embedder,
      key: "test.heavy_embedder",
      label: "Heavy embedder",
      summary: "Builds much on its way to a short answer."

    @impl true
    def models(_context),
      do: [%{id: "heavy", label: "Heavy", dimensions: 2, max_batch: 8, max_tokens: 512}]

    @impl true
    def embed(_texts, %{purpose: :query}, _context) do
      send(MishkaAutomation.Knowledge.HelpersTest, {:asked, self()})
      waits()
      {:ok, %{vectors: [[Heavy.build() / 2_500_000, 1.0]], tokens: 1, cost: nil}}
    end

    def embed(texts, _ask, _context),
      do: {:ok, %{vectors: Enum.map(texts, fn _text -> [1.0, 1.0] end), tokens: 1, cost: nil}}

    defp waits do
      if :persistent_term.get(__MODULE__, false) do
        receive do
          :go -> :ok
        end
      end
    end
  end

  defmodule Ranker do
    @moduledoc "A reranker that builds `Heavy` and keeps the order."
    use MishkaAutomation.Knowledge.Reranker,
      key: "test.heavy_ranker",
      label: "Heavy reranker",
      summary: "Builds much on its way to a short answer."

    @impl true
    def models(_context), do: [%{id: "heavy", label: "Heavy"}]

    @impl true
    def rerank(_question, documents, _ask, _context) do
      send(MishkaAutomation.Knowledge.HelpersTest, {:ranked, self()})
      1 = div(Heavy.build(), 2_500_000)
      {:ok, for({_text, at} <- Enum.with_index(documents), do: %{index: at, score: 1.0})}
    end
  end

  defmodule EmbedderHook do
    @moduledoc "Installs `MishkaAutomation.Knowledge.HelpersTest.Embedder`."
    use MishkaInstaller.Event.Hook, event: "knowledge:embedders"

    @impl true
    def call(%{modules: modules} = data),
      do:
        {:reply, %{data | modules: modules ++ [MishkaAutomation.Knowledge.HelpersTest.Embedder]}}
  end

  defmodule RankerHook do
    @moduledoc "Installs `MishkaAutomation.Knowledge.HelpersTest.Ranker`."
    use MishkaInstaller.Event.Hook, event: "knowledge:rerankers"

    @impl true
    def call(%{modules: modules} = data),
      do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Knowledge.HelpersTest.Ranker]}}
  end

  setup :automation_site

  setup do
    Process.register(self(), __MODULE__)
    on_exit(fn -> :persistent_term.erase(Embedder) end)
  end

  describe "apart/1" do
    test "stays in the process with no limit, and leaves one that has a limit" do
      assert Helpers.apart(&self/0) == self()
      assert limited(fn -> {self(), Helpers.apart(&self/0)} end) |> then(fn {a, b} -> a != b end)
    end

    test "raises, throws and exits in the caller what the call did" do
      assert limited(fn -> caught(fn -> raise ArgumentError, "no" end) end) ==
               {:error, %ArgumentError{message: "no"}}

      assert limited(fn -> caught(fn -> throw(:ball) end) end) == {:throw, :ball}
      assert limited(fn -> caught(fn -> exit(:left) end) end) == {:exit, :left}
    end
  end

  describe "a memory run" do
    setup ctx do
      :ok = plug_in(:knowledge_embedders, EmbedderHook)
      :ok = plug_in(:knowledge_rerankers, RankerHook)
      space!(ctx.site, "test.heavy_embedder")
      :ok = reranker!(ctx.site, "test.heavy_ranker")

      memory = memory!(ctx.site, actor: ctx.admin)

      for {title, days} <- [{"Refunds", 14}, {"Returns", 30}],
          do: note!(memory, title: title, text: "Refunds take #{days} days.", actor: ctx.admin)

      index!(ctx.site)
      embed!(ctx.site)

      {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
      gate_heard()
      workflow = create_workflow!(%{name: "Asks", project_id: ctx.project.id}, opts(ctx))
      settings = %{"query" => "refunds #{System.unique_integer([:positive])}"}

      %{
        plan:
          plan!([%{"id" => "find", "type" => "knowledge.search", "settings" => settings}], [],
            site_id: ctx.site.id,
            workflow_id: workflow.id
          )
      }
    end

    test "has its answer, whatever its embedder and its reranker built", ctx do
      assert {:ok, %{output: %{"hits" => [_one, _two], "said" => nil}}} =
               Memory.call(ctx.plan, %{}, actor: ctx.admin)

      assert_received {:asked, _embedder}
      assert_received {:ranked, _reranker}
    end

    test "ended while its embedder works ends the embedder too", ctx do
      :persistent_term.put(Embedder, true)
      {:ok, %{pid: run}} = Memory.start(ctx.plan, %{}, actor: ctx.admin)

      assert_receive {:asked, embedder}
      assert embedder != run
      ref = Process.monitor(embedder)
      Process.exit(run, :kill)
      assert_receive {:DOWN, ^ref, :process, ^embedder, :killed}
    end
  end

  # What `fun` answers in a process that may hold 16 MB.
  defp limited(fun) do
    fn ->
      Process.flag(:max_heap_size, %{size: 2_097_152, kill: true, error_logger: false})
      fun.()
    end
    |> Task.async()
    |> Task.await()
  end

  defp caught(call) do
    Helpers.apart(call)
  catch
    kind, reason -> {kind, reason}
  end
end
