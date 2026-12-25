# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.BudgetGateTest do
  @moduledoc """
  The budget gate on the model call (#258), against the stand-in provider: a call that would pass
  its budget, or its day's, is stopped before it is sent; at the warning line it goes on the job's
  cheaper model and says so; a judge, a workflow that forbids it and a budget without it stay on
  their model; four queries a call that goes, one with no budget; another site's budget never counts;
  a held budget and one at its line are told once; calls sent at once near a cap cannot pass it,
  with or without their `max_tokens`; a hold ends with its call, however it ended, and a refusal's
  fallback is gated like any call.
  """
  # The gate's events are plugged into per test.
  use MishkaAutomation.Test.Case, async: false

  import Ecto.Query, only: [from: 2]
  import MishkaAutomation.Test.Spend

  alias MishkaAutomation.AI.Call
  alias MishkaAutomation.AI.Hooks.BudgetGate
  alias MishkaAutomation.{Budget, Events, Spend, SpendHold, Usage}
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.{InFlight, Told}
  alias MishkaAutomation.Test.{AI, AIStandIn}
  alias MishkaCmsCore.Accounts.User
  alias MishkaCmsCore.Notify.Notification

  require Ash.Query

  defmodule Heard do
    @moduledoc false
    def call(%{budget: budget, share: share} = data) do
      send(:persistent_term.get({__MODULE__, :test}), {:budget_told, budget.id, share})
      {:reply, data}
    end
  end

  @draft %{
    "meta" => %{"name" => "Digest"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "g", "name" => "g"}],
    "steps" => [
      %{
        "id" => "note",
        "group" => "g",
        "type" => "flow.log",
        "name" => "Note",
        "settings" => %{"message" => "No model here."}
      }
    ]
  }

  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()

    %{models: models} =
      AI.provider!(stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        prices: %{"stand-in-small" => {"0", "10000"}, "stand-in-large" => {"0", "1000"}}
      )

    checked = watch_telemetry([BudgetGate.checked_event()])
    %{stand_in: stand_in, models: models, checked: checked}
  end

  # A call whose worst case is $1: no price in, 100 tokens out at $10,000 a million.
  defp ask(ctx, attrs \\ %{}),
    do:
      Map.merge(
        %{
          site_id: ctx.site.id,
          job: "default",
          messages: [%{role: "user", content: "Two words for hello."}],
          max_tokens: 100
        },
        attrs
      )

  defp answer(text), do: {:text, text, usage: %{in: 10, out: 100}}

  defp asked?(%{port: port}) do
    receive do
      {:ai_stand_in, ^port, _seen} -> true
    after
      0 -> false
    end
  end

  # A call made in a process of its own that stays alive once the call answered, so what it
  # still holds is seen before the process exits.
  defp called(fun) do
    test = self()

    caller =
      Task.async(fn ->
        send(test, {:called, self(), fun.()})

        receive do
          :done -> :ok
        end
      end)

    assert_receive {:called, pid, result} when pid == caller.pid
    {caller, result}
  end

  # The table of each query, the transaction's own begin and commit left out.
  defp tables(fun) do
    {result, sources} = queries(fun)
    {result, Enum.reject(sources, &is_nil/1)}
  end

  # The hold's time is over: written as its trigger would find it, with no wait.
  defp over!(hold) do
    MishkaAutomation.Repo.update_all(
      from(h in "mishka_automation_spend_holds", where: h.id == type(^hold.id, :binary_id)),
      set: [until: DateTime.add(DateTime.utc_now(), -1)]
    )
  end

  defp done(caller) do
    send(caller.pid, :done)
    Task.await(caller)
  end

  defp assert_held(budget, dollars),
    do:
      assert(
        budget.site_id
        |> InFlight.held()
        |> InFlight.against(budget)
        |> Decimal.equal?(dollars)
      )

  defp checked(ctx) do
    site_id = ctx.site.id
    ref = ctx.checked

    assert_receive {[:mishka_cms, :automation_budget, :checked], ^ref, measured,
                    %{site_id: ^site_id} = meta}

    {measured, meta}
  end

  describe "stopped before the call" do
    test "a call that would pass the month's budget never reaches the provider", ctx do
      budget = budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "9.50")

      assert {:error, held} = Call.text(ask(ctx))
      assert held == "Held: the site's budget of the month is spent."
      refute asked?(ctx.stand_in)

      {%{budgets: 1, worst: 1.0}, meta} = checked(ctx)
      assert %{decision: :stop, scope: :site, period: :month, share: 105} = meta
      assert meta.budget_id == budget.id
      assert Ash.read!(Usage, tenant: ctx.site.id, authorize?: false) |> length() == 1
    end

    test "a call that would pass the day's limit never reaches the provider", ctx do
      budget!(ctx.site, cap: 600)
      budget!(ctx.site, period: :day, cap: 3)
      usage!(ctx.site, cost: "2.50")

      assert {:error, "Held: the site's budget of the day is spent."} = Call.text(ask(ctx))
      refute asked?(ctx.stand_in)
      {_measured, %{decision: :stop, period: :day}} = checked(ctx)
    end

    test "a held workflow, project or person budget names itself", ctx do
      workflow = create_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts(ctx))
      budget!(ctx.site, scope: :workflow, scope_id: workflow.id, cap: 1)
      usage!(ctx.site, workflow_id: workflow.id, cost: "1.00")

      assert {:error, "Held: this workflow's budget of the month is spent."} =
               Call.text(ask(ctx, %{workflow_id: workflow.id, project_id: ctx.project.id}))

      budget!(ctx.site, scope: :project, scope_id: ctx.project.id, cap: 2)
      usage!(ctx.site, project_id: ctx.project.id, cost: "1.50")

      assert {:error, "Held: this project's budget of the month is spent."} =
               Call.text(ask(ctx, %{project_id: ctx.project.id}))

      budget!(ctx.site, scope: :person, scope_id: ctx.admin.id, period: :day, cap: 1)
      usage!(ctx.site, started_by_kind: :person, started_by_id: ctx.admin.id, cost: "0.50")

      assert {:error, "Held: this person's budget of the day is spent."} =
               Call.text(ask(ctx, %{actor_id: ctx.admin.id}))

      refute asked?(ctx.stand_in)
    end

    test "a step of a run hears what holds it, any other caller only the sentence", ctx do
      %{id: id} = budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "9.50")
      said = "Held: the site's budget of the month is spent."

      assert {:held, %{id: ^id, amount: amount, said: ^said}} =
               Call.text(ask(ctx, %{step_run_id: Ecto.UUID.generate()}))

      assert Decimal.equal?(amount, 1)
      assert {:error, ^said} = Call.text(ask(ctx))
      refute asked?(ctx.stand_in)
    end

    test "a call that alone could pass the whole cap is told so, and nothing holds it", ctx do
      budget!(ctx.site, cap: 5)

      assert {:error, said} =
               Call.text(ask(ctx, %{step_run_id: Ecto.UUID.generate(), max_tokens: 1000}))

      assert unmarked(said) ==
               "Stopped: this call could cost $10.00, more than the site's budget of the month holds in all ($5.00). Raise that amount, make the longest answer shorter, or use a cheaper model."

      refute asked?(ctx.stand_in)
      {%{worst: 10.0}, %{decision: :too_big, scope: :site}} = checked(ctx)
    end

    test "another site's budget and spend never count", ctx do
      other = automation_site(%{})
      budget!(other.site, cap: 1)
      usage!(other.site, cost: "5.00")
      budget!(ctx.site, cap: 100)

      AI.expect_call(ctx.stand_in, answer("Hello there"))
      assert {:ok, %{text: "Hello there", fell_back: nil}} = Call.text(ask(ctx))
      {_measured, %{decision: :go, share: 1}} = checked(ctx)
    end
  end

  describe "a site that switched Budget off" do
    test "its call goes past a held budget with nothing read, and its cost is kept", ctx do
      budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "10.00")
      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Installed.budget(), false, "Not now")

      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, %{text: "Hi"}} = Call.text(ask(ctx))
      assert_spent(ctx.site, :site, :month, "11.00")
      {:ok, request} = Call.Request.builder(ask(ctx))
      data = %{request: request, site_id: ctx.site.id, stop: nil}
      assert {{:reply, ^data}, []} = tables(fn -> BudgetGate.call(data) end)

      {:ok, _on} = Installed.set(ctx.admin, ctx.site.id, Installed.budget(), true)
      assert {:error, "Held: the site's budget of the month is spent."} = Call.text(ask(ctx))
    end

    test "another site's call is still held", ctx do
      other = automation_site(%{})

      {:ok, _off} =
        Installed.set(other.admin, other.site.id, Installed.budget(), false, "Not now")

      budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "10.00")
      assert {:error, "Held: " <> _budget} = Call.text(ask(ctx))
      refute asked?(ctx.stand_in)
    end
  end

  describe "the cheaper model at the warning line" do
    test "the call goes on the job's fallback and its answer says so", ctx do
      budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "7.50")
      AI.expect_call(ctx.stand_in, answer("Hi"))

      assert {:ok, answer} = Call.text(ask(ctx))
      assert answer.model == "stand-in-large"

      assert answer.fell_back == %{
               from: "stand-in-small",
               why: :budget,
               said: "The cheaper model was used: the site's budget of the month is at 85%."
             }

      assert %{body: %{"model" => "stand-in-large"}} = AI.assert_asked(ctx.stand_in)
      {_measured, %{decision: :cheaper, share: 85}} = checked(ctx)

      assert [_seeded, %Usage{model: "stand-in-large", fell_back: true}] =
               Usage
               |> Ash.Query.sort(inserted_at: :asc)
               |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    test "a judge stays on its model up to the cap", ctx do
      %{models: models} =
        AI.provider!(ctx.stand_in,
          actor: ctx.admin,
          tenant: ctx.site.id,
          job: "judge",
          models: ["judge-a", "judge-b"],
          prices: %{"judge-a" => {"0", "10000"}}
        )

      assert map_size(models) == 2
      budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "7.50")
      AI.expect_call(ctx.stand_in, answer("Pass"))

      assert {:ok, %{model: "judge-a", fell_back: nil}} = Call.text(ask(ctx, %{job: "judge"}))
      {_measured, %{decision: :near}} = checked(ctx)
    end

    test "a workflow budget that forbids it keeps the model, and stops at the cap only", ctx do
      workflow = create_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts(ctx))

      budget!(ctx.site,
        scope: :workflow,
        scope_id: workflow.id,
        cap: 10,
        at_limit: :hold
      )

      usage!(ctx.site, workflow_id: workflow.id, cost: "7.50")
      AI.expect_call(ctx.stand_in, answer("Hi"))
      flow = %{workflow_id: workflow.id}

      assert {:ok, %{model: "stand-in-small", fell_back: nil}} = Call.text(ask(ctx, flow))
      usage!(ctx.site, workflow_id: workflow.id, cost: "1.60")

      assert {:error, "Held: this workflow's budget of the month is spent."} =
               Call.text(ask(ctx, flow))
    end
  end

  describe "what one run may use" do
    test "a run that would pass its budget's limit for one run is stopped, another goes", ctx do
      %{workflow: workflow} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      budget!(ctx.site, scope: :workflow, scope_id: workflow.id, cap: 100, per_run: 2)
      flow = %{workflow_id: workflow.id, run_id: Ecto.UUID.generate()}
      AI.expect_call(ctx.stand_in, answer("Hi"))
      AI.expect_call(ctx.stand_in, answer("Hi"))

      usage!(ctx.site, workflow_id: workflow.id, run_id: flow.run_id, cost: "0.90")
      assert {:ok, %{text: "Hi"}} = Call.text(ask(ctx, flow))
      usage!(ctx.site, workflow_id: workflow.id, run_id: flow.run_id, cost: "0.50")

      assert {:error,
              "Stopped: one run may spend $2.00 at most under this workflow's budget of the month, and this call could pass it. Raise \"At most, for one run\" in that budget, or use a cheaper model."} =
               Call.text(ask(ctx, flow))

      assert {:ok, _another} = Call.text(ask(ctx, %{flow | run_id: Ecto.UUID.generate()}))
      assert {:ok, []} = {:ok, InFlight.held(ctx.site.id)}
    end

    test "a loop goes around as often as its budget lets it", ctx do
      budget!(ctx.site, cap: 100, per_loop: 2)
      budget!(ctx.site, cap: 100, period: :day, per_loop: 5)
      run = %{run_id: Ecto.UUID.generate()}
      AI.expect_call(ctx.stand_in, answer("Hi"))

      assert {:ok, _second} = Call.text(ask(ctx, Map.put(run, :visit, 2)))

      assert {:error,
              "Stopped: a loop may go around 2 times at most under the site's budget of the month. Raise \"A loop may go around at most\" in that budget, or let the loop end sooner."} =
               Call.text(ask(ctx, Map.put(run, :visit, 3)))
    end
  end

  describe "a refusal's fallback" do
    test "passes the gate: it is held when its worst case would pass the cap", ctx do
      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        job: "writing",
        models: ["write-a", "write-b"],
        prices: %{"write-a" => {"0", "10000"}, "write-b" => {"0", "100000"}}
      )

      budget!(ctx.site, cap: 11, at_limit: :hold)
      usage!(ctx.site, cost: "1.50")
      AIStandIn.add!(ctx.stand_in, [:refusal, answer("Hi")])

      assert {:error, "Held: the site's budget of the month is spent."} =
               Call.text(ask(ctx, %{job: "writing"}))

      assert %{body: %{"model" => "write-a"}} = AI.assert_asked(ctx.stand_in)
      refute asked?(ctx.stand_in)
      {%{worst: 1.0}, %{decision: :go}} = checked(ctx)
      {%{worst: 10.0}, %{decision: :stop}} = checked(ctx)
    end
  end

  describe "what it costs" do
    test "four queries a call that goes, three one that stops, one with no budget", ctx do
      data = fn ->
        {:ok, chosen} = MishkaAutomation.AI.Models.for_job(ctx.site.id, "default")
        {:ok, request} = Call.Request.builder(ask(ctx))

        %{
          request: request,
          site_id: ctx.site.id,
          job: "default",
          provider: chosen.provider,
          model: chosen.model,
          fallback: chosen.fallback,
          fall_back: nil,
          stop: nil
        }
      end

      given = data.()

      assert {{:reply, ^given}, ["mishka_automation_budgets"]} =
               tables(fn -> BudgetGate.call(given) end)

      budget!(ctx.site, cap: 100)
      budget!(ctx.site, period: :day, cap: 10)
      given = data.()

      read = [
        "mishka_automation_budgets",
        "mishka_automation_spend_holds",
        "mishka_automation_usage_days"
      ]

      hold = "mishka_automation_spend_holds"
      assert {{:reply, ^given}, tables} = tables(fn -> BudgetGate.call(given) end)
      assert tables == read ++ [hold]
      assert {:ok, [^hold]} = queries(&InFlight.release/0)

      usage!(ctx.site, cost: "10.00")
      assert {:reply, :halt, _the_first_stop_marks_it_told} = BudgetGate.call(given)

      assert {{:reply, :halt, %{stop: "Held: " <> _day}}, ^read} =
               tables(fn -> BudgetGate.call(given) end)
    end

    test "a call with no max_tokens counts its model's output limit, its tools and cache writes",
         ctx do
      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        job: "writing",
        models: ["claude-haiku-5-5"],
        fallback: false
      )

      budget!(ctx.site, cap: 100)
      {:ok, %{cost: cost, limits: %{output: limit}}} = LLMDB.model(:anthropic, "claude-haiku-5-5")
      assert cost.cache_write > cost.input
      message = "Two words for hello."

      asked =
        ask(ctx, %{job: "writing", max_tokens: nil, messages: [%{role: "user", content: message}]})

      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(asked)

      {%{worst: worst}, _meta} = checked(ctx)
      prompt = Spend.Gate.tokens(byte_size(message))
      assert_in_delta worst, (prompt * cost.cache_write + limit * cost.output) / 1_000_000, 1.0e-9

      tool =
        ReqLLM.Tool.new!(
          name: "find_note",
          description: "Finds a note by its title, for the answer to quote.",
          parameter_schema: [title: [type: :string, required: true]],
          callback: fn _args -> {:ok, "none"} end
        )

      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(Map.put(asked, :tools, [tool]))
      {%{worst: with_tool}, _meta} = checked(ctx)
      assert with_tool > worst
    end

    test "a typed price for tokens written to the cache is what the prompt may cost", ctx do
      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        job: "writing",
        models: ["claude-haiku-5-5"],
        prices: %{
          "claude-haiku-5-5" => %{price_in: 100, price_out: 0, price_cache_write: 900}
        },
        fallback: false
      )

      budget!(ctx.site, cap: 100)
      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(ask(ctx, %{job: "writing"}))

      {%{worst: worst}, _meta} = checked(ctx)
      prompt = Spend.Gate.tokens(byte_size("Two words for hello."))
      assert_in_delta worst, prompt * 900 / 1_000_000, 1.0e-9
    end

    test "a model that thinks on the OpenAI chat wire counts the room for its thinking", ctx do
      :ok = AI.plug_stand_in()

      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: :stand_in,
        wire: :openai_chat,
        job: "writing",
        models: ["thinker"],
        prices: %{"thinker" => {"0", "10000"}},
        fallback: false,
        effort: :low
      )

      budget!(ctx.site, cap: 100)
      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(ask(ctx, %{job: "writing"}))

      {%{worst: worst}, _meta} = checked(ctx)
      assert_in_delta worst, (100 + 1024) * 10_000 / 1_000_000, 1.0e-9
    end

    test "a model that thinks with a budget on the Messages wire counts what it is sent", ctx do
      :ok = AI.plug_stand_in()

      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: :stand_in,
        job: "writing",
        models: ["claude-sonnet-4-5"],
        prices: %{"claude-sonnet-4-5" => {"0", "10000"}},
        fallback: false,
        effort: :low
      )

      budget!(ctx.site, cap: 100)
      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(ask(ctx, %{job: "writing"}))

      most = AI.assert_asked(ctx.stand_in).body["max_tokens"]
      assert most == 1024 + 201
      {%{worst: worst}, _meta} = checked(ctx)
      assert_in_delta worst, most * 10_000 / 1_000_000, 0.001
    end

    test "a model with a server-side fallback counts the dearest model that may answer too",
         ctx do
      AI.provider!(ctx.stand_in,
        actor: ctx.admin,
        tenant: ctx.site.id,
        kind: "anthropic",
        models: ["claude-opus-5-5"],
        fallback: false
      )

      budget!(ctx.site, cap: 100)
      message = "Two words for hello."
      tokens = Spend.Gate.tokens(byte_size(message))

      [own | others] =
        for id <- ["claude-opus-5-5", "claude-opus-5", "claude-opus-4-8"] do
          {:ok, %{cost: cost}} = LLMDB.model(:anthropic, id)
          (tokens * max(cost.cache_write, cost.input) + 100 * cost.output) / 1_000_000
        end

      AI.expect_call(ctx.stand_in, answer("Hi"))
      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(ask(ctx))
      {%{worst: worst}, _meta} = checked(ctx)
      assert_in_delta worst, own + Enum.max(others), 1.0e-9

      assert {:ok, _answer} =
               Call.stream(ask(ctx), on_chunk: fn _piece -> :ok end)

      {%{worst: streamed}, _meta} = checked(ctx)
      assert_in_delta streamed, own, 1.0e-9
    end

    test "a step that calls no model is never gated", ctx do
      budget!(ctx.site, cap: 1)
      usage!(ctx.site, cost: "5.00")
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: @draft}, opts(ctx))

      {run, tables} =
        queries(fn ->
          run = start_run!(%{workflow_id: workflow.id}, opts(ctx))
          drain()
          MishkaAutomation.get_run!(run.id, opts(ctx))
        end)

      assert run.state == :succeeded
      refute "mishka_automation_budgets" in tables
      refute "mishka_automation_usage_days" in tables
      ref = ctx.checked
      refute_received {[:mishka_cms, :automation_budget, :checked], ^ref, _, _}
    end
  end

  describe "telling people" do
    setup do
      :persistent_term.put({Heard, :test}, self())
      on_exit(fn -> :persistent_term.erase({Heard, :test}) end)
      plug_in(Events.budget_held(), Heard)
      plug_in(Events.budget_near(), Heard)
      :ok
    end

    test "a held budget and one at its line are told once a period", ctx do
      near = budget!(ctx.site, cap: 10)
      usage!(ctx.site, cost: "7.50")

      for _call <- 1..2 do
        AI.expect_call(ctx.stand_in, answer("Hi"))
        assert {:ok, _answer} = Call.text(ask(ctx))
      end

      id = near.id
      assert_received {:budget_told, ^id, 85}
      refute_received {:budget_told, _, _}

      day = budget!(ctx.site, period: :day, cap: 1)
      assert {:error, _held} = Call.text(ask(ctx))
      assert {:error, _held} = Call.text(ask(ctx))

      id = day.id
      assert_received {:budget_told, ^id, _share}
      refute_received {:budget_told, _, _}

      # Each once in the Control room's log too, outside every run (#79).
      lines =
        MishkaAutomation.RunEvent
        |> Ash.Query.filter(is_nil(run_id))
        |> Ash.Query.sort(seq: :asc)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

      assert Enum.map(lines, &{&1.kind, &1.meta["budget_id"]}) ==
               [{"budget_near", near.id}, {"budget_held", day.id}]
    end

    test "the budget of a workflow or a project that is gone keeps its line, about neither",
         ctx do
      for scope <- [:workflow, :project] do
        # What a deletion leaves: no action sets a budget for what is not there.
        budget =
          Ash.Seed.seed!(
            Budget,
            %{scope: scope, scope_id: Ecto.UUID.generate(), cap: 1, site_id: ctx.site.id},
            tenant: ctx.site.id
          )

        told = %{budget: budget, site_id: ctx.site.id, spent: Decimal.new(1), share: 100}
        assert Told.tell(:held, told) == :ok

        assert [line] =
                 MishkaAutomation.RunEvent
                 |> Ash.Query.filter(meta["budget_id"] == ^budget.id)
                 |> Ash.read!(tenant: ctx.site.id, authorize?: false)

        assert {line.about_workflow_id, line.about_project_id} == {nil, nil}
        assert line.message =~ "a #{scope} that is gone"
      end
    end
  end

  describe "the bell" do
    defp heard(site, user) do
      Notification
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.read!(authorize?: false, tenant: site.id)
      |> Enum.map(&{&1.type, &1.body})
    end

    test "whoever set a workflow's budget and the workflow's owner hear it once", ctx do
      %{workflow: workflow} = live_workflow(%{"type" => "manual"}, site: ctx.site)
      owner = Ash.get!(User, workflow.owner_id, authorize?: false)
      setter = create_user_with_permissions!(["admin:dashboard:*"])

      budget!(ctx.site,
        scope: :workflow,
        scope_id: workflow.id,
        cap: 10,
        actor: setter
      )

      usage!(ctx.site, workflow_id: workflow.id, cost: "9.50")
      for _call <- 1..2, do: Call.text(ask(ctx, %{workflow_id: workflow.id}))

      for person <- [owner, setter] do
        assert [{"automation:budget:held", said}] = heard(ctx.site, person)

        assert said ==
                 "#{workflow.name}: its budget of $10 a month is spent. Runs stopped midway wait, and go on when it is raised or the month ends."
      end
    end

    test "a budget nobody is left of tells those who may raise it, near its line too", ctx do
      budget!(ctx.site, cap: 10, period: :day)
      usage!(ctx.site, cost: "8.00")
      AI.expect_call(ctx.stand_in, answer("Hi"))
      assert {:ok, _answer} = Call.text(ask(ctx))

      assert [{"automation:budget:near", "The site: $8.00 of $10 a day is spent."}] =
               heard(ctx.site, ctx.admin)
    end
  end

  describe "a hold ends with its call" do
    test "an errored call holds nothing once it answered", ctx do
      budget = budget!(ctx.site, cap: 100)
      AI.expect_call(ctx.stand_in, {:status, 400})

      {caller, result} = called(fn -> Call.text(ask(ctx)) end)
      assert {:error, _sentence} = result
      {%{worst: 1.0}, %{decision: :go}} = checked(ctx)
      assert_held(budget, 0)
      done(caller)
    end

    test "a snoozed call holds nothing once it answered", ctx do
      budget = budget!(ctx.site, cap: 100)
      AI.expect_call(ctx.stand_in, {:status, 429, [{"retry-after", "7"}]})

      {caller, result} = called(fn -> Call.text(ask(ctx)) end)
      assert {:snooze, _seconds} = result
      {%{worst: 1.0}, %{decision: :go}} = checked(ctx)
      assert_held(budget, 0)
      done(caller)
    end

    test "a call whose usage row was already kept holds nothing once it answered", ctx do
      budget = budget!(ctx.site, cap: 100)
      run_id = Ecto.UUID.generate()

      assert %Usage{} =
               usage!(ctx.site, key: Spend.key(run_id, "write", 1, 1, 0, 0), cost: "0.10")

      AI.expect_call(ctx.stand_in, answer("Hi"))

      {caller, result} =
        called(fn -> Call.text(ask(ctx, %{run_id: run_id, step_id: "write"})) end)

      assert {:ok, %{text: "Hi"}} = result
      assert_held(budget, 0)
      done(caller)
      assert_spent(ctx.site, :site, :month, "0.10")
    end

    test "a killed caller's hold counts until its time is over, and for nothing after", ctx do
      budget = budget!(ctx.site, cap: 10, at_limit: :hold)
      usage!(ctx.site, cost: "6.00")
      AIStandIn.add!(ctx.stand_in, [{:hold, answer("Hi")}, answer("Hi"), answer("Hi")])
      port = ctx.stand_in.port
      callers = start_supervised!(Task.Supervisor)

      killed = Task.Supervisor.async_nolink(callers, fn -> Call.text(ask(ctx)) end)
      assert_receive {:ai_stand_in_held, ^port, request}
      {_measured, %{decision: :go, share: 70}} = checked(ctx)

      Process.exit(killed.pid, :kill)
      assert_receive {:DOWN, ref, :process, _pid, :killed} when ref == killed.ref
      AIStandIn.release(request)

      assert_held(budget, 1)
      assert {:ok, %{text: "Hi"}} = Call.text(ask(ctx))
      {_measured, %{decision: :near, share: 80}} = checked(ctx)

      [hold] = Ash.read!(SpendHold, tenant: ctx.site.id, authorize?: false)
      left = DateTime.diff(hold.until, DateTime.utc_now())
      assert left in 1..240
      over!(hold)

      assert_held(budget, 0)
      assert {:ok, %{text: "Hi"}} = Call.text(ask(ctx))
      {_measured, %{decision: :near, share: 80}} = checked(ctx)
    end

    test "a stream's hold lasts as long as a step may, since its pieces may keep coming", ctx do
      budget!(ctx.site, cap: 100)
      port = ctx.stand_in.port
      AIStandIn.add!(ctx.stand_in, [{:hold, answer("Hi")}])

      stream =
        Task.async(fn -> Call.stream(ask(ctx), on_chunk: fn _piece -> :ok end) end)

      assert_receive {:ai_stand_in_held, ^port, request}
      [hold] = Ash.read!(SpendHold, tenant: ctx.site.id, authorize?: false)
      longest = MishkaAutomation.Engine.Limits.get().attempt_max
      assert DateTime.diff(hold.until, DateTime.utc_now()) in (longest - 60)..longest

      AIStandIn.release(request)
      assert {:ok, %{text: "Hi"}} = Task.await(stream)
      assert [] = Ash.read!(SpendHold, tenant: ctx.site.id, authorize?: false)
    end
  end

  describe "calls at once near the cap" do
    test "never pass it together: each holds its worst case while it is in flight", ctx do
      budget!(ctx.site, cap: 10, at_limit: :hold)
      usage!(ctx.site, cost: "7.00")
      AIStandIn.add!(ctx.stand_in, for(_ <- 1..6, do: {:hold, answer("Hi")}))
      site_id = ctx.site.id
      port = ctx.stand_in.port
      ref = ctx.checked

      tasks = for _call <- 1..6, do: Task.async(fn -> Call.text(ask(ctx)) end)
      {held, stopped} = settled(tasks, port)

      decisions =
        for _call <- 1..6 do
          assert_received {[:mishka_cms, :automation_budget, :checked], ^ref, _measured,
                           %{site_id: ^site_id, decision: decision}}

          decision
        end

      assert Enum.frequencies(decisions) == %{near: 3, stop: 3}
      assert [_, _, _] = held
      assert [{:error, "Held: " <> _}, {:error, "Held: " <> _}, {:error, "Held: " <> _}] = stopped

      assert [{:ok, _one}, {:ok, _two}, {:ok, _three}] = released(tasks, held, stopped)
      assert_spent(ctx.site, :site, :month, "10.00")
    end

    test "with no max_tokens each holds the model's own output limit and none passes it", ctx do
      budget!(ctx.site, cap: 100, at_limit: :hold)
      usage!(ctx.site, cost: "70.00")
      long = {:text, "Hi", usage: %{in: 10, out: 1024}}
      AIStandIn.add!(ctx.stand_in, for(_ <- 1..5, do: {:hold, long}))
      site_id = ctx.site.id
      port = ctx.stand_in.port
      ref = ctx.checked

      tasks = for _call <- 1..5, do: Task.async(fn -> Call.text(ask(ctx, %{max_tokens: nil})) end)
      {held, stopped} = settled(tasks, port)

      checked =
        for _call <- 1..5 do
          assert_received {[:mishka_cms, :automation_budget, :checked], ^ref, %{worst: worst},
                           %{site_id: ^site_id, decision: decision}}

          {worst, decision}
        end

      assert Enum.frequencies(checked) == %{{10.24, :near} => 2, {10.24, :stop} => 3}
      assert [_, _] = held
      assert [{:error, "Held: " <> _}, {:error, "Held: " <> _}, {:error, "Held: " <> _}] = stopped

      assert [{:ok, _one}, {:ok, _two}] = released(tasks, held, stopped)
      assert_spent(ctx.site, :site, :month, "90.48")
    end

    # What became of every call, once each is held at the provider or has answered: the held
    # requests and the answers. No clock: a call that raises ends the test by its link.
    defp settled(tasks, port) do
      refs = Map.new(tasks, &{&1.ref, &1})

      tasks
      |> Enum.map(fn _call ->
        receive do
          {:ai_stand_in_held, ^port, pid} -> {:held, pid}
          {ref, answer} when is_map_key(refs, ref) -> {:answered, answer}
        end
      end)
      |> Enum.split_with(&match?({:held, _pid}, &1))
      |> then(fn {held, answered} ->
        {Keyword.values(held), Keyword.values(answered)}
      end)
    end

    # The answers of the held calls, once let go.
    defp released(tasks, held, stopped) do
      refs = Map.new(tasks, &{&1.ref, &1})
      Enum.each(held, &AIStandIn.release/1)

      for _call <- 1..(length(tasks) - length(stopped)) do
        receive do
          {ref, answer} when is_map_key(refs, ref) -> answer
        end
      end
    end
  end
end
