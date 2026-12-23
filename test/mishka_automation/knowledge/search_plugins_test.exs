# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SearchPluginsTest do
  @moduledoc """
  Search's plugin points (#232): a retriever an extension adds is fused with `words` and reads
  through the reader's filter; a plugin on `"knowledge:search:before"` rewrites, narrows or
  refuses a question; a plugin on `"knowledge:search:after"` drops a hit, and a hit it adds is
  read again as the reader. A plugin of either event that fails refuses the search for every
  reader of it, naming the plugin, and one that says `optional?/0` is left out and said (#299; the
  page is in `MishkaAutomationWeb.KnowledgePageTest`, the hub in
  `MishkaAutomation.Hub.KnowledgeToolsTest`).
  """

  # `plug_in/2` rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]
  import MishkaAutomation.Test.Engine, only: [drain: 0]
  import MishkaAutomation.Test.Knowledge

  require Ash.Query

  alias MishkaAutomation.{Events, Knowledge, KnowledgePiece, KnowledgeRead, KnowledgeSearch, Run}
  alias MishkaAutomation.Knowledge.Search
  alias MishkaAutomation.StepType
  alias MishkaAutomation.Test.StepTypeCase
  alias MishkaInstaller.Event.{Event, ModuleStateCompiler}

  @before Events.knowledge_search_before()
  @after_search Events.knowledge_search_after()

  @moduletag :capture_log

  defmodule Titles do
    @moduledoc false
    use MishkaAutomation.Knowledge.Retriever,
      key: "test.titles",
      label: "Titles",
      summary: "Finds the pieces whose title holds the question."

    @impl true
    def retrieve(base, question, %{limit: limit}) do
      base
      |> Ash.Query.filter(contains(title, ^question.text))
      |> Ash.Query.limit(limit)
      |> Ash.read()
      |> case do
        {:ok, pieces} -> {:ok, %{pieces: pieces, looked_in: nil}}
        {:error, error} -> {:error, error}
      end
    end
  end

  defmodule TitlesToo do
    @moduledoc false
    def call(%{modules: modules} = data), do: {:reply, %{data | modules: modules ++ [Titles]}}
  end

  defmodule Rewrite do
    @moduledoc false
    def call(%{question: "refuse me"} = data),
      do: {:reply, %{data | refuse: "Ask the desk instead."}}

    def call(%{question: "money back"} = data),
      do: {:reply, %{data | question: "refund", options: %{data.options | limit: 1}}}

    def call(data), do: {:reply, data}
  end

  defmodule Broken do
    @moduledoc false
    def call(_data), do: raise("broken plugin")
  end

  defmodule DropAndAdd do
    @moduledoc false
    def call(%{hits: hits} = data) do
      added = Process.get(:added_piece)
      kept = Enum.reject(hits, &(&1.title == "Dropped"))

      {:reply, %{data | hits: kept ++ [%{hit(added) | title: "Added"}]}}
    end

    defp hit(piece_id),
      do: %{
        item_id: nil,
        note_id: nil,
        record_id: nil,
        title: nil,
        source: "note",
        scope: :site,
        score: 0.5,
        share: %{meaning: 0.0, words: 1.0},
        passages: [],
        cite: %{
          piece_id: piece_id,
          title: nil,
          source: "note",
          note_id: nil,
          record_id: nil,
          version: 1,
          address: nil,
          piece: 0,
          passage: ""
        }
      }
  end

  defmodule Refuses do
    @moduledoc false
    def call(data), do: {:reply, %{data | refuse: "Never this one."}}
  end

  # A shop's plugin that keeps supplier prices out of what its reader finds, on the day it breaks.
  defmodule HidesPrices do
    @moduledoc false
    def call(%{question: question}), do: raise("no price list for #{question}")
  end

  defmodule WrongAnswer do
    @moduledoc false
    def call(data), do: Process.get(:wrong_answer).(data)
  end

  defmodule Synonyms do
    @moduledoc false
    def optional?, do: true
    def call(%{question: "money back"} = data), do: {:reply, %{data | question: "refunds"}}
    def call(%{question: question}), do: raise("no synonym of #{question}")
  end

  defmodule Reorders do
    @moduledoc false
    def optional?, do: true

    def call(%{hits: hits} = data),
      do:
        {:reply, %{data | hits: hits |> Enum.reverse() |> Enum.map(&Map.put(&1, :note, "seen"))}}
  end

  defmodule Oversteps do
    @moduledoc false
    def optional?, do: true
    def call(data), do: Process.get(:overstep).(data)
  end

  setup :automation_site

  setup %{site: site, admin: admin} do
    {:ok, memory} = Knowledge.site_memory(site.id)

    %{
      memory: memory,
      note: note!(memory, title: "Refunds", text: "Refunds take fourteen days.", actor: admin)
    }
  end

  test "a retriever an extension adds is fused with words", ctx do
    plug_in(:knowledge_retrievers, TitlesToo)

    note!(ctx.memory,
      title: "Refund desk",
      text: "The desk is on the second floor.",
      actor: ctx.admin
    )

    index!(ctx.site)

    result = search(ctx.admin, "Refund")
    assert result.mode == :hybrid
    assert result.arms == ["words", "test.titles"]
    assert [%{share: %{words: words}} | _rest] = result.hits
    assert words > 0 and words < 1
    refute_leaks(result, ctx.admin)
  end

  test "before: a plugin rewrites and narrows a question, or refuses it with a sentence", ctx do
    plug_in(MishkaAutomation.Events.knowledge_search_before(), Rewrite)
    index!(ctx.site)

    ctx.admin |> search("money back") |> assert_found(ctx.note)
    assert {:error, "Ask the desk instead."} = Knowledge.search("refuse me", ctx.admin)
  end

  test "after: a plugin drops a hit, and a hit it adds is kept only when the reader may read it",
       ctx do
    plug_in(MishkaAutomation.Events.knowledge_search_after(), DropAndAdd)
    note!(ctx.memory, title: "Dropped", text: "Refunds of gifts are dropped.", actor: ctx.admin)
    owner = reader(ctx.site, permissions: ["admin:dashboard:automation:knowledge:write"])
    note!(nil, title: "Theirs", text: "My own notes.", actor: owner)
    index!(ctx.site)

    [theirs] =
      KnowledgePiece
      |> Ash.Query.filter(title == "Theirs")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    Process.put(:added_piece, theirs.id)

    result = search(ctx.admin, "refunds")
    assert Enum.map(result.hits, & &1.title) == ["Refunds"]
    assert result.dropped == 2

    [refunds] =
      KnowledgePiece
      |> Ash.Query.filter(title == "Refunds")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    Process.put(:added_piece, refunds.id)
    assert ["Added"] = Enum.map(search(ctx.admin, "gifts").hits, & &1.title)
  end

  describe "a plugin that fails" do
    setup ctx do
      note!(ctx.memory,
        title: "Refund prices",
        text: "Refunds of dear parcels.",
        actor: ctx.admin
      )

      index!(ctx.site)
      :ok
    end

    defp named(plugin), do: "Refused: a plugin failed: #{inspect(plugin)}."
    defp left_out(plugin), do: "A plugin failed and was left out: #{inspect(plugin)}."
    defp titles(hits), do: hits |> Enum.map(& &1.title) |> Enum.sort()

    defp run!(ctx, type, settings) do
      draft = %{
        "meta" => %{"name" => "Asks #{System.unique_integer([:positive])}"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [
          %{
            "id" => "find",
            "group" => "g",
            "type" => type,
            "name" => "Find",
            "settings" => settings
          }
        ]
      }

      {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    end

    # The step itself, in a memory run.
    defp step(ctx) do
      {:ok, settings} = StepType.KnowledgeSearch.Settings.builder(%{"query" => "refunds"})

      context =
        [site_id: ctx.site.id, actor: ctx.admin, step_id: "find"]
        |> StepTypeCase.context()
        |> Map.merge(%{
          memory: true,
          run_id: "run-key",
          origin: %{
            workflow_id: create_workflow!(%{project_id: ctx.project.id}, opts(ctx)).id,
            run_id: "run-key",
            depth: 0
          },
          knowledge: %{"reads" => [ctx.memory.id]}
        })

      StepType.KnowledgeSearch.run(%{settings: settings, input: %{}}, context)
    end

    @script ~S"""
    local found, why = knowledge.search("refunds")
    if not found then return { why = why } end
    return { count = #found.hits, said = found.said }
    """

    for {event, plugin} <- [{@before, HidesPrices}, {@after_search, Broken}] do
      @event event
      @plugin plugin

      test "on #{event} refuses the search and the ask, and keeps nothing of them", ctx do
        {event, plugin} = {@event, @plugin}
        ref = watch_telemetry([Search.plugin_failed_event(), Search.span_event() ++ [:stop]])
        site_id = ctx.site.id

        plug_in(event, plugin)
        {refused, log} = with_log(fn -> Knowledge.search("refunds", ctx.admin) end)
        assert refused == {:error, named(plugin)}
        assert log =~ inspect(plugin)
        refute log =~ "refunds"

        assert_received {[_, _, :plugin, :failed], ^ref, %{count: 1}, told}

        assert told == %{
                 event: event,
                 plugin: plugin,
                 optional: false,
                 site_id: site_id,
                 caller: :page
               }

        assert_received {[_, _, :search, :stop], ^ref, %{hits: 0}, %{mode: :refused}}
        assert Knowledge.ask("refunds", ctx.admin) == {:error, named(plugin)}
        assert Ash.read!(KnowledgeSearch, tenant: site_id, authorize?: false) == []
      end
    end

    test "refuses a step once, with the sentence", ctx do
      plug_in(@after_search, Broken)
      run = run!(ctx, "knowledge.search", %{"query" => "refunds"})

      assert run.state == :failed
      assert inspect(run.error) =~ named(Broken)
      assert Ash.read!(KnowledgeRead, tenant: ctx.site.id, authorize?: false) == []
    end

    test "refuses a script's search", ctx do
      plug_in(@after_search, Broken)

      output = run!(ctx, "script.lua", %{"code" => @script}).data["steps"]["find"]["output"]
      assert %{"why" => why} = output["result"] || output
      assert why == named(Broken)
    end

    test "refuses before a plugin that would refuse with its own sentence", ctx do
      plug_in(@before, Broken, %{priority: 10})
      plug_in(@before, Refuses, %{priority: 90})
      assert Knowledge.search("refunds", ctx.admin) == {:error, named(Broken)}
    end

    test "refuses when it answers what the moment before does not take", ctx do
      plug_in(@before, WrongAnswer)

      for wrong <- [
            &{:error, &1},
            &{:reply, Map.delete(&1, :options)},
            &{:reply, %{&1 | refuse: true}},
            &{:reply, %{&1 | reader: nil}},
            &{:reply, %{&1 | question: <<255>>}},
            &{:reply, put_in(&1, [:options, :limit], "3")}
          ] do
        Process.put(:wrong_answer, wrong)
        assert Knowledge.search("refunds", ctx.admin) == {:error, named(WrongAnswer)}
      end
    end

    test "refuses when it answers what the moment after does not take", ctx do
      plug_in(@after_search, WrongAnswer)

      for wrong <- [
            &{:reply, %{&1 | hits: nil}},
            &{:reply, %{&1 | hits: Enum.map(&1.hits, fn hit -> Map.delete(hit, :note_id) end)}},
            &{:reply, %{&1 | hits: [%{title: "Added"} | &1.hits]}}
          ] do
        Process.put(:wrong_answer, wrong)
        assert Knowledge.search("refunds", ctx.admin) == {:error, named(WrongAnswer)}
      end
    end

    test "plugins that cannot run refuse the search, and a step may try again", ctx do
      plug_in(@after_search, Reorders)
      plugin = %Event{name: Reorders, event: @after_search, extension: :mishka_automation}
      :ok = ModuleStateCompiler.create([plugin], @after_search, [Reorders])

      said = "Refused: the search's plugins are not ready. Try again in a moment."
      assert Knowledge.search("refunds", ctx.admin) == {:error, said}
      {:ok, reader} = Knowledge.Reader.new(ctx.admin)
      assert Search.outcome("refunds", reader) == {:refused, :not_ready, said}
      assert {:error, %{message: ^said, retryable: true}} = step(ctx)
    end

    test "is not tried again by a step", ctx do
      plug_in(@before, Broken)
      said = named(Broken)
      assert {:error, %{message: ^said, retryable: false}} = step(ctx)
    end

    test "is left out when it is optional, and every reader is told", ctx do
      ref = watch_telemetry([Search.plugin_failed_event()])
      plug_in(@before, Synonyms)
      found = search(ctx.admin, "refunds")

      assert titles(found.hits) == ["Refund prices", "Refunds"]
      assert found.said == left_out(Synonyms)
      assert_received {_failed, ^ref, %{count: 1}, %{plugin: Synonyms, optional: true}}

      assert {:ok, %{said: said, sources: [_, _]}} = Knowledge.ask("refunds", ctx.admin)
      assert said == left_out(Synonyms)
      assert search(ctx.admin, "money back").said == nil

      run = run!(ctx, "knowledge.search", %{"query" => "refunds"})
      assert %{"output" => %{"said" => ^said, "count" => 2}} = run.data["steps"]["find"]

      output = run!(ctx, "script.lua", %{"code" => @script}).data["steps"]["find"]["output"]
      assert %{"said" => ^said, "count" => 2} = output["result"] || output
    end

    test "is left out of a question with no word too, and never empties one", ctx do
      plug_in(@before, Oversteps)
      Process.put(:overstep, &{:reply, %{&1 | question: " "}})

      assert %{hits: [_, _], said: said} = search(ctx.admin, "refunds")
      assert said == left_out(Oversteps)
      Process.put(:overstep, fn _data -> :broken end)
      assert %{hits: [], said: ^said} = search(ctx.admin, "?!")
    end

    test "an optional plugin orders the hits and adds notes of its own", ctx do
      first = search(ctx.admin, "refunds")
      plug_in(@after_search, Reorders)
      found = search(ctx.admin, "refunds")

      assert found.said == nil and found.dropped == 0

      assert Enum.map(found.hits, & &1.item_id) ==
               first.hits |> Enum.map(& &1.item_id) |> Enum.reverse()

      assert Enum.all?(found.hits, &(&1.note == "seen"))
    end

    test "an optional plugin that refuses, narrows or halts the search is left out", ctx do
      plug_in(@before, Oversteps)

      for overstep <- [
            &{:reply, %{&1 | refuse: "No."}},
            &{:reply, put_in(&1, [:options, :limit], 1)},
            &{:reply, :halt, &1}
          ] do
        Process.put(:overstep, overstep)
        assert %{hits: [_, _], said: said} = search(ctx.admin, "refunds")
        assert said == left_out(Oversteps)
      end
    end

    test "an optional plugin that drops, adds or changes a hit is left out", ctx do
      plug_in(@after_search, Oversteps)

      for overstep <- [
            &{:reply, %{&1 | hits: tl(&1.hits)}},
            &{:reply, %{&1 | hits: [hd(&1.hits) | &1.hits]}},
            &{:reply, %{&1 | hits: [hd(&1.hits), hd(&1.hits)]}},
            &{:reply, %{&1 | hits: Enum.map(&1.hits, fn hit -> %{hit | passages: []} end)}}
          ] do
        Process.put(:overstep, overstep)
        assert %{hits: [_, _] = hits, said: said} = search(ctx.admin, "refunds")
        assert titles(hits) == ["Refund prices", "Refunds"] and said == left_out(Oversteps)
      end
    end

    test "a gate still hides its hits when an optional plugin beside it fails", ctx do
      defmodule Hides do
        @moduledoc false
        def call(%{hits: hits} = data),
          do: {:reply, %{data | hits: Enum.reject(hits, &(&1.title == "Refund prices"))}}
      end

      plug_in(@after_search, Oversteps, %{priority: 10})
      plug_in(@after_search, Hides, %{priority: 90})
      Process.put(:overstep, fn _data -> exit(:gone) end)

      assert %{hits: [%{title: "Refunds"}], said: said} = search(ctx.admin, "refunds")
      assert said == left_out(Oversteps)
    end

    test "adds no query, left out or not", ctx do
      {:ok, reader} = Knowledge.Reader.new(ctx.admin)
      {{:ok, _found}, alone} = queries(fn -> Knowledge.search("refunds", reader) end)
      plug_in(@before, Synonyms)
      plug_in(@after_search, Reorders)
      {{:ok, _found}, plugged} = queries(fn -> Knowledge.search("refunds", reader) end)
      assert plugged == alone
    end
  end
end
