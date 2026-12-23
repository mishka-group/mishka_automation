# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Run.AnswerTest do
  @moduledoc """
  What a run answers whoever started it (#146): the values of its first "Answer the caller" step
  and one word, never anything else of the run; as soon as there is something to say, a run that
  waits for a person at once; read as the person who asks, on the run's own site; and a hundred
  callers that wait at once ask the database nothing until the answer is there.
  """
  # The test step types are plugged into the node's `automation:steps` event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.API
  alias MishkaAutomation.Run.Answer
  alias MishkaAutomation.Settings.Switch
  alias MishkaAutomation.Test.{AtWork, Memory}
  alias MishkaCmsCore.Accounts.AdminSite

  @long 30_000

  setup do
    AtWork.listen()
    plug_in(:step_types, MishkaAutomation.Test.Hooks.AtWorkSteps)
  end

  setup :automation_site

  defp step(id, type, settings \\ %{}),
    do: %{"id" => id, "type" => type, "name" => id, "group" => "main", "settings" => settings}

  defp at_work(id), do: step(id, "test.at_work")
  defp says(id, values), do: step(id, "flow.answer", %{"values" => values})

  defp start!(ctx, steps, input \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Answers"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => steps,
      "pipes" => []
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    {:ok, run} = API.start_run(ctx.site.id, ctx.admin, workflow.id, input)
    run
  end

  defp jobs, do: Task.async(fn -> drain() end)

  defp at_step(id) do
    assert_receive {:at_work, ^id, pid}
    pid
  end

  defp asked(ctx, run, opts \\ []), do: API.run_answer(ctx.site.id, ctx.admin, run.id, opts)

  describe "the answer" do
    test "is what the first Answer step hands out, while the run goes on; a second one changes nothing",
         ctx do
      steps = [
        says("told", %{"total" => "{{input.price}}", "text" => "Order {{input.id}}"}),
        at_work("after"),
        says("again", %{"total" => 0})
      ]

      run = start!(ctx, steps, %{"id" => 7, "price" => 12, "note" => "inner"})
      jobs = jobs()
      after_it = at_step("after")

      assert {:ok, told} = asked(ctx, run, wait: @long)

      assert told == %{
               result: :answered,
               answer: %{"total" => 12, "text" => "Order 7"},
               run_id: run.id,
               number: run.number
             }

      AtWork.finish(after_it, {:ok, %{outcome: "ok", output: %{}}})
      Task.await(jobs)
      assert {:ok, ^told} = asked(ctx, run)
    end

    test "hides a secret of the run, under any name it is given and inside a text", ctx do
      steps = [
        says("told", %{
          "code" => "{{input.api_key}}",
          "all" => "{{input}}",
          "line" => "sent with token=sk-typed"
        })
      ]

      run = start!(ctx, steps, %{"api_key" => "sk-run", "id" => 7})
      drain()

      assert {:ok, %{answer: answer}} = asked(ctx, run)

      assert answer == %{
               "code" => "[hidden]",
               "all" => %{"api_key" => "[hidden]", "id" => 7},
               "line" => "sent with token=[hidden]"
             }
    end

    test "a run that ends with none says ended, and nothing it read or did", ctx do
      run = start!(ctx, [step("log", "flow.log", %{"message" => "inner"})], %{"note" => "inner"})
      drain()

      assert {:ok, %{result: :ended, answer: nil} = told} = asked(ctx, run)
      refute inspect(told) =~ "inner"
    end
  end

  describe "the wait" do
    test "a run that fails says failed as it fails, not why", ctx do
      run = start!(ctx, [at_work("works")])
      jobs = jobs()
      works = at_step("works")
      waiting = watch_telemetry([Answer.waiting_event()])
      caller = Task.async(fn -> asked(ctx, run, wait: @long) end)
      assert_receive {_event, ^waiting, _none, %{run_id: _id}}

      AtWork.finish(works, {:error, %{message: "inner: the bank said no", retryable: false}})
      Task.await(jobs)

      assert {:ok, %{result: :failed, answer: nil} = told} = Task.await(caller)
      refute inspect(told) =~ "inner"
    end

    test "a run a person stops says stopped as it is stopped", ctx do
      run = start!(ctx, [at_work("works")])
      waiting = watch_telemetry([Answer.waiting_event()])
      caller = Task.async(fn -> asked(ctx, run, wait: @long) end)
      assert_receive {_event, ^waiting, _none, _meta}

      MishkaAutomation.cancel_run!(run, %{reason: "inner"}, opts(ctx))
      assert {:ok, %{result: :stopped, answer: nil}} = Task.await(caller)
    end

    test "a run that waits for a person says waiting at once; one that waits for a time is waited for",
         ctx do
      asks =
        start!(ctx, [
          step("ask", "approval", %{"prompt" => "Go?", "answered_by" => ["role:publisher"]})
        ])

      later = start!(ctx, [step("nap", "delay", %{"seconds" => 3600})])
      drain()

      given = watch_telemetry([Answer.given_event()])
      assert {:ok, %{result: :waiting, answer: nil}} = asked(ctx, asks, wait: @long)
      assert_receive {_event, ^given, %{waited_ms: waited}, %{result: :waiting}}
      assert waited < @long

      waiting = watch_telemetry([Answer.waiting_event()])
      caller = Task.async(fn -> asked(ctx, later, wait: @long) end)
      assert_receive {_event, ^waiting, _none, _meta}
      MishkaAutomation.cancel_run!(later, opts(ctx))
      assert {:ok, %{result: :stopped}} = Task.await(caller)
    end

    test "an answer that is not there when the wait is over says running", ctx do
      run = start!(ctx, [at_work("works"), says("told", %{"ok" => true})])
      assert {:ok, %{result: :running, answer: nil}} = asked(ctx, run, wait: 1)
      assert {:ok, %{result: :running, answer: nil}} = asked(ctx, run)
    end

    test "a hundred callers wait at once: each reads the run as it comes and as it is told, nothing between",
         ctx do
      run = start!(ctx, [at_work("works"), says("told", %{"ok" => true})])
      jobs = jobs()
      works = at_step("works")
      waiting = watch_telemetry([Answer.waiting_event()])

      callers =
        for _n <- 1..100, do: Task.async(fn -> Answer.wait(ctx.site.id, run.id, @long) end)

      for _n <- 1..100, do: assert_receive({_event, ^waiting, _none, _meta})

      # The site's other work is not held up, and none of the hundred asks anything meanwhile.
      {_runs, queried} =
        Memory.queries_anywhere(fn -> MishkaAutomation.list_runs!(opts(ctx)) end)

      assert Enum.reject(queried, &is_nil/1) |> Enum.uniq() == ["mishka_automation_runs"]

      AtWork.finish(works, {:ok, %{outcome: "ok", output: %{}}})
      told = Task.await_many(callers)
      Task.await(jobs)
      assert Enum.uniq(told) == [Answer.now(ctx.site.id, run.id)]
      assert [{:ok, %{result: :answered, answer: %{"ok" => true}}}] = Enum.uniq(told)
      assert Registry.count_match(Answer.registry(), ctx.site.id, :_) == 0
    end

    test "a site's callers over its limit are told where the run stands at once", ctx do
      Application.put_env(:mishka_automation, Answer, at_once: 1)
      on_exit(fn -> Application.delete_env(:mishka_automation, Answer) end)
      run = start!(ctx, [at_work("works")])
      waiting = watch_telemetry([Answer.waiting_event()])
      first = Task.async(fn -> Answer.wait(ctx.site.id, run.id, @long) end)
      assert_receive {_event, ^waiting, _none, _meta}

      assert {:ok, %{result: :running}} = Answer.wait(ctx.site.id, run.id, @long)

      MishkaAutomation.cancel_run!(run, opts(ctx))
      assert {:ok, %{result: :stopped}} = Task.await(first)
    end
  end

  describe "who hears it" do
    setup ctx do
      run = start!(ctx, [says("told", %{"ok" => true})])
      drain()
      %{run: run, other: create_site!()}
    end

    test "a site admin on their site and a master on it; nobody of another site", ctx do
      stranger =
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.other.id)

      master = AdminSite.acting(create_user_with_permissions!(["*"], site_id: nil), ctx.site.id)

      assert {:ok, %{result: :answered}} = asked(ctx, ctx.run)
      assert {:ok, %{result: :answered}} = API.run_answer(ctx.site.id, master, ctx.run.id)

      assert {:error, :not_found} = API.run_answer(ctx.site.id, stranger, ctx.run.id)
      assert {:error, :not_found} = API.run_answer(ctx.other.id, stranger, ctx.run.id)
      assert {:error, :not_found} = API.run_answer(ctx.other.id, master, ctx.run.id)
      assert :error = Answer.now(ctx.other.id, ctx.run.id)
    end

    test "a person who may read runs, not one with no right to them, and nobody while Automation is off",
         ctx do
      reads =
        create_user_with_permissions!(["admin:dashboard:automation:run"], site_id: ctx.site.id)

      none = create_user_with_permissions!(["admin:dashboard:blog"], site_id: ctx.site.id)

      assert {:error, :not_found} = API.run_answer(ctx.site.id, none, ctx.run.id)
      assert API.run_answer(ctx.site.id, reads, ctx.run.id) == read_as(ctx, reads)

      {:ok, _off} =
        ["*"] |> create_user_with_permissions!(site_id: nil) |> Switch.off(ctx.site.id, "Not now")

      assert {:error, :not_available} = asked(ctx, ctx.run)
    end

    # The answer follows the run's own read: a reader outside the run's project sees neither.
    defp read_as(ctx, person) do
      case MishkaAutomation.get_run(ctx.run.id, opts(ctx, person)) do
        {:ok, _run} -> Answer.now(ctx.site.id, ctx.run.id)
        {:error, _not_theirs} -> {:error, :not_found}
      end
    end

    test "an address opens its own run on its own site, until it is old or changed", ctx do
      "http" <> _rest = address = Answer.address("shop.test", ctx.site.id, ctx.run.id)
      token = address |> String.split("/") |> List.last()

      assert {:ok, ctx.run.id} == Answer.run_of(token, ctx.site.id)
      assert :error = Answer.run_of(token, ctx.other.id)
      assert :error = Answer.run_of(token <> "x", ctx.site.id)

      Application.put_env(:mishka_automation, Answer, kept: -1)
      on_exit(fn -> Application.delete_env(:mishka_automation, Answer) end)
      assert :error = Answer.run_of(token, ctx.site.id)
    end
  end
end
