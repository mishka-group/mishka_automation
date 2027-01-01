# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Guard.FloorInRunsTest do
  @moduledoc """
  What a run with words from outside may do by itself (#390), a test for each line of the table of
  `MishkaAutomation.Guard.Floor` that names a step: level 4 throughout, where nobody is asked otherwise. The
  lines of an agent with tools are in `test/mishka_automation/ai/agent_outside_words_test.exs`.
  """
  # The engine's jobs and the plugin events are every test's.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.API
  alias MishkaAutomation.Guard.Ahead
  alias MishkaAutomation.Memory.Plan
  alias MishkaAutomation.Test.Work

  require Ash.Query

  @url "https://example.com/hook"

  setup do
    :ok = plug_in(:step_types, MishkaAutomation.Test.Hooks.WorkSteps)
    Work.reset()
  end

  setup :automation_site
  setup :set_req_test_to_shared

  setup do
    test = self()

    stub_net(fn conn ->
      send(test, {:sent, conn.method})
      Req.Test.json(conn, %{"status" => "ok"})
    end)
  end

  defp step(id, type, settings),
    do: %{"id" => id, "group" => id, "type" => type, "name" => id, "settings" => settings}

  defp post(id, text),
    do: step(id, "http", %{"url" => @url, "method" => "POST", "body" => text})

  defp ask(prompt),
    do: step("ask", "approval", %{"prompt" => prompt, "answered_by" => ["role:editor"]})

  defp flow(steps, more \\ %{}) do
    pipes =
      for [from, to] <- Enum.chunk_every(steps, 2, 1, :discard) do
        on = if from["type"] == "approval", do: %{"on" => "approved"}, else: %{}
        Map.merge(%{"from" => from["id"], "to" => to["id"]}, on)
      end

    Map.merge(
      %{
        "meta" => %{"name" => "Floor"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => for(%{"id" => id} <- steps, do: %{"key" => id, "name" => id}),
        "steps" => steps,
        "pipes" => pipes
      },
      more
    )
  end

  defp flow!(ctx, steps, more \\ %{}) do
    %{project_id: ctx.project.id, draft: flow(steps, more)}
    |> published_workflow!(opts(ctx))
    |> at_level!(4)
  end

  defp start!(ctx, workflow, words \\ {:outside, "Nina"}) do
    input = %{"text" => "Hi", "n" => 3}
    {:ok, run} = API.start_run(ctx.site.id, ctx.admin, workflow.id, input, words: words)
    drain()
    reload(ctx, run)
  end

  defp reload(ctx, run), do: MishkaAutomation.get_run!(run.id, opts(ctx))

  defp cards(ctx, run),
    do:
      MishkaAutomation.Wait
      |> Ash.Query.filter(run_id == ^run.id and state == :open)
      |> Ash.read!(opts(ctx))

  defp answer!(ctx, card, answer) do
    MishkaAutomation.answer_wait!(card, answer, opts(ctx))
    drain()
  end

  test "free text in a step that reaches outside waits for a person, who is told why", ctx do
    workflow = flow!(ctx, [post("send", "{{input.text}}")])
    run = start!(ctx, workflow)

    assert run.state == :waiting
    assert [%{purpose: :level_gate, decision: decision} = card] = cards(ctx, run)
    assert decision["why"] =~ "words that came from outside the site"
    assert decision["may_vouch"]
    refute_received {:sent, _method}

    answer!(ctx, card, %{"answer" => "approved"})
    assert reload(ctx, run).state == :succeeded
    assert_received {:sent, "POST"}
  end

  test "the same step asks nobody when the words are the site's own", ctx do
    run = start!(ctx, flow!(ctx, [post("send", "{{input.text}}")]), nil)
    assert run.state == :succeeded
    assert cards(ctx, run) == []
    assert_received {:sent, "POST"}
  end

  test "a step that can be taken back goes by its level", ctx do
    run = start!(ctx, flow!(ctx, [step("work", "test.work", %{})]))
    assert run.state == :succeeded
    assert cards(ctx, run) == []
  end

  test "a step filled with typed answers alone goes by its level", ctx do
    check =
      step("check", "condition", %{
        "rules" => [%{"path" => "input.n", "op" => "gt", "value" => 1}]
      })

    run = start!(ctx, flow!(ctx, [check, post("send", "{{steps.check.output.holds}}")]))

    assert run.state == :succeeded
    assert cards(ctx, run) == []
    assert_received {:sent, "POST"}
  end

  describe "an approval on the way" do
    test "that showed the very words is enough", ctx do
      run = start!(ctx, flow!(ctx, [ask("Send {{input.text}}?"), post("send", "{{input.text}}")]))
      assert [%{purpose: :step} = card] = cards(ctx, run)

      answer!(ctx, card, %{"answer" => "approved"})
      assert reload(ctx, run).state == :succeeded
      assert_received {:sent, "POST"}
    end

    test "that did not show them is not", ctx do
      run = start!(ctx, flow!(ctx, [ask("Send it?"), post("send", "{{input.text}}")]))
      assert [card] = cards(ctx, run)

      answer!(ctx, card, %{"answer" => "approved"})
      assert [%{purpose: :level_gate, step_id: "send"}] = cards(ctx, run)
      refute_received {:sent, _method}
    end
  end

  describe "I read it, go on" do
    test "lets the rest of that run go by its level, and no other run", ctx do
      workflow = flow!(ctx, [post("one", "{{input.text}}"), post("two", "{{input.text}}")])
      run = start!(ctx, workflow)
      assert [card] = cards(ctx, run)

      answer!(ctx, card, %{"answer" => "approved", "vouch" => true})
      assert reload(ctx, run).state == :succeeded
      assert_received {:sent, "POST"}
      assert_received {:sent, "POST"}

      assert [_asks_again] = cards(ctx, start!(ctx, workflow))
    end

    test "an approval without it is for that step alone", ctx do
      run =
        start!(ctx, flow!(ctx, [post("one", "{{input.text}}"), post("two", "{{input.text}}")]))

      assert [card] = cards(ctx, run)

      answer!(ctx, card, %{"answer" => "approved"})
      assert [%{step_id: "two"}] = cards(ctx, run)
    end

    test "does not hold for words a later step brings", ctx do
      steps = [post("one", "{{input.text}}"), post("two", "{{steps.one.output.body}}")]
      run = start!(ctx, flow!(ctx, steps))
      assert [card] = cards(ctx, run)

      answer!(ctx, card, %{"answer" => "approved", "vouch" => true})
      assert [%{step_id: "two"}] = cards(ctx, run)
    end

    test "names no marks itself: an answer that does is not heard", ctx do
      run =
        start!(ctx, flow!(ctx, [post("one", "{{input.text}}"), post("two", "{{input.text}}")]))

      assert [card] = cards(ctx, run)

      marks = card.decision["touched"]
      answer!(ctx, card, %{"answer" => "approved", "vouched" => marks})
      assert [%{step_id: "two"}] = cards(ctx, run)
    end
  end

  describe "a run in memory" do
    test "is told at publish that a step would send words from outside on", ctx do
      webhook = %{"triggers" => [%{"type" => "webhook"}]}
      draft = flow([post("send", "{{input.text}}")], webhook)

      assert %{"send" => [%{"door" => "webhook"}]} = Ahead.read(draft, ctx.site.id)
      assert "memory_outside_words" in rules(draft, ctx)
      refute "memory_outside_words" in rules(flow([post("send", "Hi")], webhook), ctx)
      refute "memory_outside_words" in rules(flow([post("send", "{{input.text}}")]), ctx)
    end

    defp rules(draft, ctx),
      do: for(%{rule: rule} <- Plan.findings(draft, ctx.site.id, level: 4), do: rule)
  end

  test "what a step will read is told through steps, and ends at a typed answer", ctx do
    page = step("page", "http", %{"url" => @url, "method" => "GET"})
    said = step("said", "data.transform", %{"set" => %{"x" => "{{steps.page.output.body}}"}})

    check =
      step("check", "condition", %{
        "rules" => [%{"path" => "steps.said.output.x", "op" => "not_empty"}]
      })

    draft =
      flow([
        page,
        said,
        check,
        post("free", "{{steps.said.output.x}}"),
        post("typed", "{{steps.check.output.holds}}")
      ])

    read = Ahead.read(draft, ctx.site.id)
    assert %{"said" => [%{"door" => "http", "step" => "page"}], "free" => [_mark]} = read
    refute is_map_key(read, "typed")
    refute is_map_key(read, "page")
  end
end
