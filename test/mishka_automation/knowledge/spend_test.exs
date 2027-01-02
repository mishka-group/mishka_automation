# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.SpendTest do
  @moduledoc """
  What Knowledge's calls to a model provider cost (#294), on a `Req.Test` provider: an embed
  batch, a question and a rerank each keep a usage row of their own kind and pass the budget gate,
  its holds, the provider's monthly cap and the plugins of a model call. A batch with no room
  waits, keeps what is embedded and goes on once there is room; one that crashed after it was paid
  counts once. A search never waits: it answers by its words, or in its first order, and says why.
  """
  # The plugins, the embed queue and the provider's stub are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval, only: [suite!: 2, case!: 3, run!: 1]
  import MishkaAutomation.Test.Memory, only: [gate_heard: 0, plan!: 3]
  import MishkaAutomation.Test.Spend

  require Ash.Query

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.Knowledge.{Embedder, Reader, Reranker, Spaces}

  alias MishkaAutomation.{
    Events,
    Knowledge,
    KnowledgeSpace,
    KnowledgeVector,
    Memory,
    Model,
    ModelProvider,
    Repo,
    Run,
    Spend,
    SpendHold,
    Usage
  }

  alias MishkaCmsCore.Settings

  @spent "Held: the site's budget of the month is spent."
  @text "A refund takes fourteen days from the day the desk hears of it."

  defmodule Watched do
    @moduledoc false
    # What the before and after plugins were handed, told to the test; one that is asked to
    # changes a word, or stops the call.
    def call(%{answer: answer} = data) do
      send(test(), {:after, data.request.job, answer.usage})
      {:reply, data}
    end

    def call(%{kind: kind} = data) do
      send(test(), {:before, kind, data.job, Enum.map(data.request.messages, & &1.content)})

      case :persistent_term.get({__MODULE__, :does}, nil) do
        {:stop, sentence} -> {:reply, :halt, %{data | stop: sentence}}
        :mask -> {:reply, %{data | request: masked(data.request)}}
        nil -> {:reply, data}
      end
    end

    def does(what), do: :persistent_term.put({__MODULE__, :does}, what)

    defp masked(request),
      do: %{
        request
        | messages:
            Enum.map(
              request.messages,
              &%{&1 | content: String.replace(&1.content, "desk", "***")}
            )
      }

    defp test, do: :persistent_term.get({__MODULE__, :test})
  end

  defmodule Crash do
    @moduledoc false
    # Stands in the middle of a batch's job once its usage row is kept, until its process ends.
    def call(%{usage: %{kind: :knowledge}} = data) do
      send(:persistent_term.get({__MODULE__, :test}), {:paid, self()})

      receive do
        :go_on -> {:reply, data}
      end
    end

    def call(data), do: {:reply, data}
  end

  setup :automation_site

  setup ctx do
    provider =
      on_provider!(ctx.site,
        actor: ctx.admin,
        kind: "openai_compatible",
        name: "Vectors",
        wire: :openai_chat,
        base_url: "https://93.184.215.10/v1",
        keys: ["sk-test-vectors"]
      )

    # $1 a token, so a call of n tokens costs n dollars.
    model!(ctx, provider, "vectors-1", Decimal.new(1_000_000))
    {:ok, memory} = Knowledge.site_memory(ctx.site.id)
    test = self()
    Req.Test.set_req_test_to_shared()
    on_exit(fn -> Req.Test.set_req_test_to_private() end)

    Req.Test.stub(Embedder.ReqLlm, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      texts = List.wrap(JSON.decode!(body)["input"])
      send(test, {:sent, texts, Repo.in_transaction?()})

      Req.Test.json(conn, %{
        "object" => "list",
        "data" =>
          for {_text, at} <- Enum.with_index(texts) do
            %{"object" => "embedding", "index" => at, "embedding" => [0.1, 0.2, 0.3]}
          end,
        "model" => "vectors-1",
        "usage" => %{"prompt_tokens" => 2, "total_tokens" => 2}
      })
    end)

    %{provider: provider, memory: memory}
  end

  defp model!(ctx, provider, id, price) do
    Model
    |> Ash.Changeset.for_create(
      :add,
      %{provider_id: provider.id, model_id: id, name: id, price_in: price, added_by_hand?: true},
      opts(ctx)
    )
    |> Ash.create!()
  end

  defp on_vectors!(ctx),
    do: space!(ctx.site, "req_llm", model: "vectors-1", settings: %{"provider" => "vectors"})

  defp written!(ctx, title),
    do: note!(ctx.memory, title: title, text: "#{title}. #{@text}", actor: ctx.admin)

  # What a small space is measured against, kept as its first question on a node would.
  defp measured!(ctx),
    do:
      ctx.site.id
      |> Spaces.live()
      |> Spaces.keep_plain(fn _plain -> {:ok, [[0.2, -0.1, 0.0]]} end)

  defp space(ctx) do
    KnowledgeSpace
    |> Ash.Query.filter(state == :live)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  defp vectors(ctx), do: Ash.count!(KnowledgeVector, tenant: ctx.site.id, authorize?: false)

  defp usages(ctx) do
    Usage
    |> Ash.Query.sort(inserted_at: :asc, id: :asc)
    |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end

  # A month budget of $100 with everything spent, and what lets calls go again.
  defp spent_out!(ctx) do
    budget = budget!(ctx.site, cap: 100)
    usage!(ctx.site, cost: "100")
    budget
  end

  defp raise!(ctx, budget),
    do: budget |> Ash.Changeset.for_update(:change, %{cap: 500}, opts(ctx)) |> Ash.update!()

  defp sent do
    receive do
      {:sent, texts, transaction?} -> [{texts, transaction?} | sent()]
    after
      0 -> []
    end
  end

  defp tables(fun) do
    {result, sources} = queries(fun)

    {result,
     sources
     |> Enum.reject(&is_nil/1)
     |> Enum.map(&String.replace(&1, ~r/^mishka_automation_/, ""))}
  end

  defp waiting_jobs do
    Oban.Job
    |> Repo.all()
    |> Enum.filter(&(&1.queue == "knowledge_embed" and &1.state == "scheduled"))
  end

  describe "a batch" do
    test "keeps one usage row of its own kind, in the site's budget and against no person", ctx do
      budget!(ctx.site, cap: 100)
      on_vectors!(ctx)
      written!(ctx, "Refunds")
      written!(ctx, "Returns")
      index!(ctx.site)
      embed!(ctx.site)

      assert [{texts, false}] = sent(), "one call, with no transaction open while it answers"
      assert [_, _] = texts

      assert [usage] = usages(ctx)
      assert %{kind: :knowledge, job: "knowledge.embed", model: "vectors-1"} = usage
      assert usage.provider_id == ctx.provider.id
      assert usage.tokens_in == 2 and Decimal.equal?(usage.cost, 2)
      assert usage.cost_from == :price_list
      assert {usage.person_id, usage.run_id, usage.project_id} == {nil, nil, nil}
      assert_spent(ctx.site, :site, :month, 2)

      space = space(ctx)
      assert {space.tokens, space.embedded, space.batch_held} == {2, 2, nil}
      assert Decimal.equal?(space.cost, 2)
      assert Ash.count!(SpendHold, tenant: ctx.site.id, authorize?: false) == 0
    end

    test "whose process is ended while the provider works keeps one row of no known cost", ctx do
      budget!(ctx.site, cap: 100)
      on_vectors!(ctx)
      written!(ctx, "Refunds")
      index!(ctx.site)
      test = self()

      Req.Test.stub(Embedder.ReqLlm, fn conn ->
        send(test, {:asked, self()})

        receive do
          :go_on -> conn
        end
      end)

      kept = watch_telemetry([Spend.recorded_event()])
      job = Task.async(fn -> embed!(ctx.site) end)
      assert_receive {:asked, _provider}
      Task.shutdown(job, :brutal_kill)

      assert_receive {_event, ^kept, _nothing, %{kind: :knowledge, cost_from: :none}}
      assert [%{tokens_in: 0, cost_from: :none, job: "knowledge.embed"} = row] = usages(ctx)
      assert row.key =~ Spend.Cut.suffix()
    end

    test "passes the gate once, whatever pieces it holds", ctx do
      budget!(ctx.site, cap: 1_000)
      on_vectors!(ctx)
      for at <- 1..12, do: written!(ctx, "Note #{at}")
      index!(ctx.site)
      checked = watch_telemetry([BudgetGate.checked_event()])
      space = space(ctx)

      {_space, tables} =
        tables(fn ->
          space
          |> Ash.Changeset.for_update(:embed, %{}, tenant: ctx.site.id, authorize?: false)
          |> Ash.update!()
        end)

      assert_received {_event, ^checked, %{budgets: 1}, _meta}
      refute_received {_event, ^checked, _measured, _meta}

      assert tables == [
               # The provider with its keys and its model's row, then the batch.
               "model_providers",
               "models",
               "model_provider_keys",
               "knowledge_pieces",
               # The gate: the budgets, the calls in flight, what was spent, its own hold.
               "budgets",
               "spend_holds",
               "usage_days",
               "spend_holds",
               # The call's key, its usage row, its hold let go and the budgets it brought near.
               "connections",
               "usages",
               "usage_days",
               "spend_holds",
               "budgets",
               # The pieces still there, their vectors, the two counts and the space.
               "knowledge_pieces",
               "knowledge_vectors",
               "knowledge_pieces",
               "knowledge_vectors",
               "knowledge_spaces"
             ]

      assert vectors(ctx) == 12
    end

    test "with no room it waits, keeps what is embedded, and goes on by itself once there is",
         ctx do
      on_vectors!(ctx)
      written!(ctx, "Refunds")
      index!(ctx.site)
      embed!(ctx.site)
      assert vectors(ctx) == 1
      sent()

      budget = spent_out!(ctx)
      written!(ctx, "Returns")
      index!(ctx.site)
      ref = watch_telemetry([Embedder.span_event() ++ [:stop]])
      assert %{success: success, failure: 0, snoozed: 0} = embed!(ctx.site)
      assert success >= 1

      assert_received {_event, ^ref, %{count: 1}, %{outcome: :held, purpose: :document}}
      assert sent() == []
      space = space(ctx)
      assert {space.batch_held, space.failure, space.embedded} == {@spent, nil, 1}
      assert vectors(ctx) == 1

      assert [%{scheduled_at: at}] = waiting_jobs()
      assert DateTime.diff(at, DateTime.utc_now()) in 50..61

      raise!(ctx, budget)
      embed!(ctx.site, with_scheduled: true)

      assert [{["Returns" <> _rest], false}] = sent(), "the first note is not embedded again"
      assert %{batch_held: nil, embedded: 2} = space(ctx)
      assert waiting_jobs() == []
      assert Enum.count(usages(ctx), &(&1.kind == :knowledge)) == 2
    end

    test "waits at its provider's monthly cap, and for a plugin that stops it", ctx do
      ctx.provider
      |> Ash.Changeset.for_update(
        :update,
        %{limits: %{"cap" => 50, "at_cap" => "stop"}},
        opts(ctx)
      )
      |> Ash.update!()

      usage!(ctx.site,
        kind: :knowledge,
        provider: ctx.provider.kind,
        provider_id: ctx.provider.id,
        cost: "50"
      )

      on_vectors!(ctx)
      written!(ctx, "Refunds")
      index!(ctx.site)
      embed!(ctx.site)
      assert space(ctx).batch_held =~ "Held: Vectors's cap of the month is reached."

      ModelProvider
      |> Ash.get!(ctx.provider.id, tenant: ctx.site.id, authorize?: false)
      |> Ash.Changeset.for_update(:update, %{limits: %{"cap" => 0}}, opts(ctx))
      |> Ash.update!()

      watch_plugins!({:stop, "Held: not on a Friday."})
      # One round: a held batch queues itself again, so a drain with recursion would never end.
      embed!(ctx.site, with_scheduled: true, with_recursion: false)
      assert space(ctx).batch_held == "Held: not on a Friday."
      assert sent() == [] and vectors(ctx) == 0
    end

    test "that crashed once it was paid runs again and counts once", ctx do
      budget!(ctx.site, cap: 100)
      on_vectors!(ctx)
      written!(ctx, "Refunds")
      index!(ctx.site)
      :persistent_term.put({Crash, :test}, self())
      :ok = plug_in(Events.spend_recorded(), Crash)
      space = space(ctx)

      job =
        spawn(fn ->
          space
          |> Ash.Changeset.for_update(:embed, %{}, tenant: ctx.site.id, authorize?: false)
          |> Ash.update!()
        end)

      ref = Process.monitor(job)
      assert_receive {:paid, ^job}
      Process.exit(job, :kill)
      assert_receive {:DOWN, ^ref, :process, ^job, :killed}
      assert vectors(ctx) == 0 and length(usages(ctx)) == 1

      # The row is a duplicate now, so no plugin hears of it again.
      embed!(ctx.site)

      assert vectors(ctx) == 1
      assert [%{kind: :knowledge}] = usages(ctx)
      assert_spent(ctx.site, :site, :month, 2)
      assert length(sent()) == 2
    end

    test "two jobs of one space take turns, so a piece is sent once", ctx do
      on_vectors!(ctx)
      for at <- 1..3, do: written!(ctx, "Note #{at}")
      index!(ctx.site)
      space = space(ctx)

      1..2
      |> Enum.map(fn _job ->
        Task.async(fn ->
          space
          |> Ash.Changeset.for_update(:embed, %{}, tenant: ctx.site.id, authorize?: false)
          |> Ash.update!()
        end)
      end)
      |> Task.await_many()

      assert [{texts, false}] = sent()
      assert [_, _, _] = texts
      assert vectors(ctx) == 3
      assert [_] = usages(ctx)
    end

    test "a note edited while its batch is out loses its vector, and the others keep theirs",
         ctx do
      on_vectors!(ctx)
      note = written!(ctx, "Refunds")
      written!(ctx, "Returns")
      index!(ctx.site)
      :persistent_term.put({Crash, :test}, self())
      :ok = plug_in(Events.spend_recorded(), Crash)
      space = space(ctx)

      job =
        Task.async(fn ->
          space
          |> Ash.Changeset.for_update(:embed, %{}, tenant: ctx.site.id, authorize?: false)
          |> Ash.update!()
        end)

      assert_receive {:paid, pid}

      note
      |> Ash.Changeset.for_update(:edit, %{text: "Something else."}, opts(ctx))
      |> Ash.update!()

      index!(ctx.site)
      send(pid, :go_on)
      assert %{embedded: 1} = Task.await(job)
      assert vectors(ctx) == 1
    end
  end

  describe "a search" do
    setup ctx do
      on_vectors!(ctx)
      written!(ctx, "Refunds")
      index!(ctx.site)
      embed!(ctx.site)
      measured!(ctx)
      sent()
      :ok
    end

    test "keeps its question's row against the person who asked, once a question", ctx do
      budget!(ctx.site, cap: 100)

      {:ok, reader} = Reader.new(ctx.admin)
      assert %{model: "vectors-1"} = Spaces.live(ctx.site.id)

      {{:ok, found}, tables} = tables(fn -> Knowledge.search("refund days", reader) end)
      assert found.mode == :hybrid and found.said == nil
      assert [{["refund days"], false}] = sent()

      assert %{kind: :knowledge, job: "knowledge.query"} = usage = List.last(usages(ctx))
      assert usage.person_id == ctx.admin.id and usage.started_by_kind == :person

      # The question's own, once: its provider, the gate, the key, the row and its hold; then the
      # seven every search by meaning makes.
      asked = [
        "model_providers",
        "models",
        "model_provider_keys",
        "budgets",
        "spend_holds",
        "usage_days",
        "spend_holds",
        "connections",
        "usages",
        "usage_days",
        "spend_holds",
        "budgets"
      ]

      {of_question, of_search} = Enum.split(tables, length(asked))
      assert of_question == asked and length(of_search) == 7

      {_found, again} = tables(fn -> Knowledge.search("refund days", reader) end)
      assert again == of_search
      assert length(usages(ctx)) == 2 and sent() == []
    end

    test "with no room it answers by its words at once, and says so", ctx do
      spent_out!(ctx)

      found = search(ctx.admin, "refund days")
      assert found.mode == :words and found.arms == ["words"]
      assert found.said == "Searched by words alone. #{@spent}"
      assert [%{title: "Refunds"}] = found.hits
      assert sent() == []
      assert Enum.count(usages(ctx), &(&1.kind == :knowledge)) == 1

      assert {:ok, %{said: "Searched by words alone. " <> _why, sources: [_one]}} =
               Knowledge.ask("refund days", ctx.admin)
    end

    test "with its provider down it answers by its words, and says so", ctx do
      for {status, why} <- [
            {500, "The provider answered 500: Out of order"},
            {429, "The provider asked to slow down."}
          ] do
        Req.Test.stub(Embedder.ReqLlm, fn conn ->
          conn
          |> Plug.Conn.put_status(status)
          |> Req.Test.json(%{"error" => %{"message" => "Out of order"}})
        end)

        found = search(ctx.admin, "refund days")
        assert found.mode == :words and length(found.hits) == 1
        assert unmarked(found.said) == "Searched by words alone. #{why}"
      end

      assert length(usages(ctx)) == 1
    end
  end

  describe "a rerank" do
    # Only Cohere's own host offers rerank models. `config/test.exs` names it, so its name is never
    # looked up and the call goes to the stub; the resolver here tells the test and knows no name,
    # so nothing could leave this machine.
    setup do
      test = self()
      suites = Application.fetch_env!(:mishka_automation, :resolver)
      on_exit(fn -> Application.put_env(:mishka_automation, :resolver, suites) end)

      Application.put_env(:mishka_automation, :resolver, fn host, _family ->
        send(test, {:looked_up, to_string(host)})
        {:error, :nxdomain}
      end)
    end

    setup ctx do
      reranker =
        on_provider!(ctx.site,
          actor: ctx.admin,
          kind: "openai_compatible",
          name: "Cohere",
          base_url: "https://api.cohere.ai/compatibility/v1",
          keys: ["co-test-rerank"]
        )

      settings = %{"provider" => "cohere"}
      [%{id: id} | _rest] = Reranker.ReqLlm.models(%{site_id: ctx.site.id, settings: settings})
      reranker!(ctx.site, "req_llm", model: id, settings: settings)
      on_exit(fn -> reranker!(ctx.site, nil) end)
      test = self()

      Req.Test.stub(Reranker.ReqLlm, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        %{"documents" => documents} = JSON.decode!(body)
        send(test, {:sent, documents, Repo.in_transaction?()})
        last = length(documents) - 1

        Req.Test.json(conn, %{
          "id" => "rerank-1",
          "results" =>
            for(at <- last..0//-1, do: %{"index" => at, "relevance_score" => 0.1 + at / 10}),
          "meta" => %{"billed_units" => %{"search_units" => 1}}
        })
      end)

      written!(ctx, "Refunds")
      written!(ctx, "Returns")
      index!(ctx.site)
      %{reranker: reranker, model: id}
    end

    test "keeps its row, and says it has no known price until the site types one", ctx do
      found = search(ctx.admin, "refund days")
      assert found.reranked and found.said == nil
      assert [{[_first, _second], false}] = sent()

      assert [%{kind: :knowledge, job: "knowledge.rerank"} = usage] = usages(ctx)
      assert usage.cost_from == :none and usage.tokens_in > 0
      assert usage.provider_id == ctx.reranker.id and usage.person_id == ctx.admin.id

      assert %{cost: cost, unpriced_calls: 1} =
               ctx.site.id
               |> Spend.Page.month(ctx.admin)
               |> Map.fetch!(:parts)
               |> Enum.find(&(&1.kind == :knowledge))

      assert Decimal.equal?(cost, 0)

      model!(ctx, ctx.reranker, ctx.model, Decimal.new(1_000_000))
      search(ctx.admin, "refund days")
      assert %{cost_from: :price_list, cost: cost, tokens_in: tokens} = List.last(usages(ctx))
      assert Decimal.equal?(cost, tokens)
      refute_received {:looked_up, _host}
    end

    test "with no room keeps the first order, and says so", ctx do
      model!(ctx, ctx.reranker, ctx.model, Decimal.new(1))
      fused = search(ctx.admin, "refund days", rerank: false)
      spent_out!(ctx)

      found = search(ctx.admin, "refund days")
      refute found.reranked
      assert found.said == "The hits keep their first order. #{@spent}"
      assert Enum.map(found.hits, & &1.item_id) == Enum.map(fused.hits, & &1.item_id)
      assert sent() == []
      refute_received {:looked_up, _host}
    end
  end

  describe "a run's search" do
    setup ctx do
      on_vectors!(ctx)
      written!(ctx, "Refunds")
      index!(ctx.site)
      embed!(ctx.site)
      measured!(ctx)
      {:ok, _made} = Knowledge.ensure_memories(ctx.site.id)
      sent()
      :ok
    end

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

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
    end

    @script ~S"""
    local found = assert(knowledge.search("refund days"))
    return { count = #found.hits, said = found.said or "" }
    """

    test "is that try's, and counts in its project's and its workflow's budgets", ctx do
      for {type, settings, at} <- [
            {"knowledge.search", %{"query" => "refund window"}, 1},
            {"script.lua", %{"code" => String.replace(@script, "days", "length")}, 2}
          ] do
        run = run!(ctx, type, settings)
        assert run.state == :succeeded
        assert [_question] = sent()

        usage = List.last(usages(ctx))
        assert {usage.kind, usage.job} == {:knowledge, "knowledge.query"}
        assert {usage.run_id, usage.workflow_id} == {run.id, run.workflow_id}
        assert {usage.project_id, usage.person_id} == {ctx.project.id, ctx.admin.id}
        assert {:ok, _id} = Ecto.UUID.cast(usage.step_run_id)
        assert_spent(ctx.site, {:project, ctx.project.id}, :month, 2 * at)
        assert_spent(ctx.site, {:workflow, run.workflow_id}, :month, 2)
      end
    end

    test "with no room goes on by words, and its output says so", ctx do
      budget!(ctx.site, scope: :project, scope_id: ctx.project.id, cap: 5)
      usage!(ctx.site, project_id: ctx.project.id, cost: "5")

      run = run!(ctx, "knowledge.search", %{"query" => "refund days"})
      assert run.state == :succeeded

      assert %{"outcome" => "found", "output" => %{"said" => said, "hits" => [_hit]}} =
               run.data["steps"]["find"]

      assert said =~ "Searched by words alone. Held: " and said =~ "budget of the month is spent."

      run = run!(ctx, "script.lua", %{"code" => @script})
      assert %{"output" => output} = run.data["steps"]["find"]
      assert %{"count" => 1, "said" => ^said} = output["result"] || output
      assert sent() == []
    end

    test "counts against the budget of its group, in a durable run and in a memory run", ctx do
      # A question costs its two words and may cost $4, so a second one could pass $5.
      budgets = [%{"group" => "g", "name" => "Find", "cap" => 5}]

      steps = fn word ->
        for {id, query} <- [{"one", "refund #{word}"}, {"two", "refund #{word}s"}],
            do: %{"id" => id, "type" => "knowledge.search", "settings" => %{"query" => query}}
      end

      draft = %{
        "meta" => %{"name" => "Asks twice"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "Find", "budget" => 5}],
        "steps" =>
          Enum.map(steps.("first"), &Map.merge(&1, %{"group" => "g", "name" => &1["id"]}))
      }

      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
      drain()
      run = Ash.get!(Run, run.id, tenant: ctx.site.id, authorize?: false)
      said = ~s(the budget for the group "Find" is reached)

      assert [{["refund first"], _transaction?}] = sent()
      assert run.data["steps"]["one"]["output"]["said"] in [nil, ""]
      assert run.data["steps"]["two"]["output"]["said"] =~ said

      {:ok, _on} = Settings.put(Memory.sites_key(), [ctx.site.id])
      gate_heard()

      for word <- ["third", "fifth"] do
        plan =
          plan!(
            Enum.map(steps.(word), &Map.put(&1, "group_budgets", budgets)),
            [%{"from" => "one", "on" => "found", "to" => "two"}],
            site_id: ctx.site.id,
            workflow_id: workflow.id
          )

        assert {:ok, %{output: %{"said" => second}}} =
                 Memory.call(plan, %{}, actor: ctx.admin, key: "an event of the shop")

        question = "refund " <> word
        assert [{[^question], _transaction?}] = sent()
        assert second =~ said, "each run has the whole budget"
      end
    end

    test "through the hub names its run and workflow", ctx do
      run = run!(ctx, "knowledge.search", %{"query" => "refund first"})
      origin = %{workflow_id: run.workflow_id, run_id: run.id, depth: 0}
      sent()

      assert {:ok, %{said: nil, hits: [_hit]}} =
               Knowledge.Agent
               |> Ash.ActionInput.for_action(:read_hits, %{query: "refund by hub"},
                 actor: ctx.admin,
                 tenant: ctx.site.id,
                 context: %{shared: %{automation_origin: origin}}
               )
               |> Ash.run_action()

      assert [_question] = sent()
      usage = List.last(usages(ctx))
      assert {usage.run_id, usage.workflow_id} == {run.id, run.workflow_id}
      assert usage.project_id == ctx.project.id
    end
  end

  describe "an eval suite" do
    test "whose search is held fails its run with the reason, and never marks the words", ctx do
      on_vectors!(ctx)
      note = written!(ctx, "Refunds")
      index!(ctx.site)
      embed!(ctx.site)
      measured!(ctx)
      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "window", question: "refund days", expect: [note])
      budget = spent_out!(ctx)

      assert %{state: :failed, failure: failure} = run!(suite)

      assert failure ==
               "A search gave less than it has to give. Searched by words alone. #{@spent}"

      raise!(ctx, budget)
      assert %{state: :done, about: %{"mode" => "hybrid"}, passing: 1} = run!(suite)
      # An eval's question is no person's.
      assert %{job: "knowledge.query", person_id: nil} = List.last(usages(ctx))
    end
  end

  test "a small space's first question also embeds everyday sentences, once and as no person's",
       ctx do
    on_vectors!(ctx)
    written!(ctx, "Refunds")
    index!(ctx.site)
    embed!(ctx.site)
    sent()
    sentences = Spaces.sentences()

    assert %{mode: :hybrid, hits: [_hit]} = search(ctx.admin, "refund days")
    assert [{["refund days"], false}, {^sentences, false}] = sent()

    assert [_batch, question, plain] = usages(ctx)
    assert {question.job, question.person_id} == {"knowledge.query", ctx.admin.id}
    assert {plain.job, plain.person_id} == {"knowledge.embed", nil}

    search(ctx.admin, "refund rules")
    assert [{["refund rules"], false}] = sent()
  end

  test "the plugins of a model call read a batch and its answer, and what they change is sent",
       ctx do
    watch_plugins!(:mask)
    on_vectors!(ctx)
    written!(ctx, "Refunds")
    index!(ctx.site)
    embed!(ctx.site)

    assert_received {:before, :embed, "knowledge.embed", [text]}
    assert text =~ "the desk hears"
    assert [{[masked], false}] = sent()
    assert masked =~ "the *** hears" and not (masked =~ "desk")

    assert_received {:after, "knowledge.embed",
                     %{tokens_in: 2, cost: 2.0, cost_from: :price_list}}
  end

  test "another site's budget holds nothing here", ctx do
    other = create_site!()
    budget!(other, cap: 1)
    usage!(other, cost: "1")

    on_vectors!(ctx)
    written!(ctx, "Refunds")
    index!(ctx.site)
    embed!(ctx.site)
    assert %{batch_held: nil, embedded: 1} = space(ctx)
  end

  defp watch_plugins!(does) do
    :persistent_term.put({Watched, :test}, self())
    Watched.does(does)

    on_exit(fn ->
      :persistent_term.erase({Watched, :test})
      Watched.does(nil)
    end)

    :ok = plug_in(Call.before_event(), Watched)
    :ok = plug_in(Call.after_event(), Watched)
  end
end
