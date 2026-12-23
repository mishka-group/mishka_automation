# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.EvalPluginTest do
  @moduledoc """
  Knowledge's eval suite (#242) with what plugs into node-wide events, so sync: a plugin's cases
  on `"knowledge:eval:cases"` run, can be held back, never changed or removed by hand, and go
  when the plugin stops shipping them; a case that does not build is dropped and told; a run
  whose search plugin fails says so and grades nothing; and a new embedding space waits for a run on it and goes live only when it reaches the bar.
  """

  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaAutomation.Test.Knowledge
  import MishkaAutomation.Test.KnowledgeEval

  alias MishkaAutomation.{EvalCase, Knowledge, KnowledgeSpace}
  alias MishkaAutomation.Knowledge.{Eval, Parser}

  defmodule Cases do
    @moduledoc false
    def call(%{cases: cases} = data) do
      shipped =
        case :persistent_term.get({__MODULE__, :ship}, :all) do
          :all ->
            [
              %{
                name: "refunds by title",
                question: "refund policy",
                expect: [%{title: "Refund policy"}]
              },
              %{name: "broken", question: "", expect: []}
            ]

          :none ->
            []
        end

      {:reply, %{data | cases: cases ++ shipped}}
    end
  end

  defmodule BrokenGate do
    @moduledoc false
    def call(_data), do: raise("broken gate")
  end

  setup :automation_site

  setup %{site: site} do
    {:ok, memory} = Knowledge.site_memory(site.id)
    on_exit(fn -> :persistent_term.erase({Cases, :ship}) end)
    %{memory: memory}
  end

  describe "a plugin's cases" do
    setup do
      :ok = plug_in(Eval.cases_event(), Cases)
    end

    test "run, can be held back, and are never changed or removed by hand", ctx do
      note!(ctx.memory,
        title: "Refund policy",
        text: "Refunds take fourteen days.",
        actor: ctx.admin
      )

      index!(ctx.site)
      suite = suite!(ctx.site, ctx.admin)
      ref = watch_telemetry([Parser.dropped_event()])

      run = run!(suite)

      assert %{cases: 1, passing: 1} = run
      assert_case(run, "refunds by title", state: :pass, rank: 1)

      assert_received {[:mishka_cms, :automation_knowledge, :plugin, :dropped], ^ref, %{count: 1},
                       %{what: :eval_case}}

      [kase] = Ash.read!(EvalCase, opts(ctx))
      assert %{origin: :plugin, name: "refunds by title"} = kase

      assert {:error, %Ash.Error.Invalid{}} =
               MishkaAutomation.edit_eval_case(kase, %{name: "mine"}, opts(ctx))

      assert {:error, %Ash.Error.Invalid{}} = MishkaAutomation.remove_eval_case(kase, opts(ctx))

      assert {:ok, %{held: true}} =
               MishkaAutomation.hold_eval_case(kase, %{held: true}, opts(ctx))

      run!(suite)
      assert [%{held: true, origin: :plugin}] = Ash.read!(EvalCase, opts(ctx))

      :persistent_term.put({Cases, :ship}, :none)
      run!(suite)
      assert [] = Ash.read!(EvalCase, opts(ctx))
    end

    test "a plugin's case cannot take the name of a case written by hand", ctx do
      note = note!(ctx.memory, title: "Refund policy", text: "Refunds.", actor: ctx.admin)
      index!(ctx.site)
      suite = suite!(ctx.site, ctx.admin)
      case!(suite, "refunds by title", question: "refunds", expect: [note])

      run!(suite)

      assert [%{origin: :hand, input: %{"question" => "refunds"}}] =
               Ash.read!(EvalCase, opts(ctx))
    end
  end

  @tag :capture_log
  test "a run whose search plugin fails stops with the sentence, never graded as found nothing",
       ctx do
    note = note!(ctx.memory, title: "Refund policy", text: "Refunds.", actor: ctx.admin)
    index!(ctx.site)
    suite = suite!(ctx.site, ctx.admin)
    case!(suite, "refunds", question: "refunds", expect: [note])
    :ok = plug_in(MishkaAutomation.Events.knowledge_search_after(), BrokenGate)

    assert %{state: :failed, failure: failure} = run!(suite)
    assert failure == "Refused: a plugin failed: #{inspect(BrokenGate)}."
  end

  describe "a new embedding space" do
    @good [["refund", "money back"], ["shipping", "delivery"]]
    @bad [["shipping", "delivery", "money back"], ["refund"]]

    setup ctx do
      stub_embedder(ctx.site, @good)

      refunds =
        note!(ctx.memory,
          title: "Refunds",
          text: "A refund takes fourteen days.",
          actor: ctx.admin
        )

      for day <- ~w(Monday Tuesday Wednesday) do
        note!(ctx.memory,
          title: "Shipping #{day}",
          text: "Shipping and delivery on #{day}.",
          actor: ctx.admin
        )
      end

      index!(ctx.site)
      embed!(ctx.site)

      suite = suite!(ctx.site, ctx.admin, bar: 100, stops: :space, runs_on: :hand)
      case!(suite, "money back", question: "money back", expect: [refunds], within: 1)
      assert %{passing: 1} = run!(suite)
      %{suite: suite}
    end

    defp space(space),
      do: Ash.get!(KnowledgeSpace, space.id, tenant: space.site_id, authorize?: false)

    test "that fails the bar does not go live, and search keeps the old one", ctx do
      new = stub_embedder(ctx.site, @bad, model: "concepts.v2")
      embed!(ctx.site)

      assert %{state: :building, held: "It waits for its eval suite to run on it."} = space(new)

      drain!()
      run = last_run(ctx.suite)
      assert %{why: "space", asked_for: %{"space_id" => id}, passed: false} = run
      assert id == new.id

      assert %{state: :building, held: held} = space(new)
      assert held =~ "under its bar of 100%"
      assert [%{state: :live, model: "concepts"}] = live(ctx.site)
    end

    test "that reaches the bar goes live after its run", ctx do
      new = stub_embedder(ctx.site, @good, model: "concepts.v2")
      embed!(ctx.site)
      assert %{state: :building} = space(new)

      drain!()

      assert %{why: "space", passed: true} = last_run(ctx.suite)
      assert %{state: :live, held: nil} = space(new)
    end
  end

  defp live(site) do
    KnowledgeSpace
    |> Ash.Query.filter(state == :live)
    |> Ash.read!(tenant: site.id, authorize?: false)
  end
end
