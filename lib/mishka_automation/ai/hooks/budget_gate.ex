# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.BudgetGate do
  @moduledoc """
  The budget gate (#258): a plugin on `"automation:ai:before_call"`, so every model call, a step's
  or a turn of an agent's, is checked before it is sent, and nothing else is.

  For one call it reads, in one short transaction:

    1. every budget the call counts against, locked until the transaction ends
       (`MishkaAutomation.Spend.applies/2`: the site's, its project's, its workflow's and its
       person's, for the day and the month);
    2. what the calls still in flight hold against each (`MishkaAutomation.Spend.InFlight`);
    3. what each spent in its period (`MishkaAutomation.Spend.spent/2`), read after the holds: a
       call that ends in between is counted twice for a moment, never not at all;
    4. and, for a call that goes, writes its own hold.

  Four queries, one when no budget applies, one more when a budget says what one run may spend
  (`per_run`: what the run spent already), and one to let the hold go. Calls that share a
  budget pass these one after another, on any number of nodes, so each sees every hold taken
  before it and none passes a cap together with another. The lock is never held while the model
  is asked.

  What a call holds is its worst case (`MishkaAutomation.Spend.Gate.worst/3`), worked out before
  the transaction:

    * its prompt, a token for every four bytes of its system prompt, its messages and its tools'
      definitions, at the model's input price, or at `llm_db`'s cache-write price when that is
      higher (a call with the prompt cache writes its prompt at it);
    * its `max_tokens` at the model's output price, with the room a model that thinks gets
      (`MishkaAutomation.AI.Provider.most_tokens/4`, as the call sends it); with none, the
      model's own output limit in
      `llm_db`, which ReqLLM sends by default, else 1024 on the Messages wire (ReqLLM's own
      default there) and 4096 on the others (ReqLLM's fallback for a model it does not know);
    * the same again at the prices of the dearest model the provider may ask itself when this one
      refuses (`server_fallback`, `c:MishkaAutomation.AI.Provider.server_fallback/1`): both
      attempts of such a call are billed.

  The prices are the model row's, else `llm_db`'s for the model the call sends
  (`MishkaAutomation.Spend.listing/1`, as the call's own cost reads them). A model with no price
  anywhere counts as zero, as its usage row does: a budget holds back nothing for it.
  `MishkaAutomation.Spend.Gate` decides on the tightest budget:

    * on track: the call goes;
    * at the warning line, when the budget (`at_limit: :cheaper`), the job (`cheaper_at_warning`
      of `MishkaAutomation.AI.Job`) and the workflow's budget allow it and the job has a fallback:
      the call moves to the fallback (`fall_back:`), and its answer says "The cheaper model was
      used: … is at n%" in `fell_back.said`, for the step's log; else it goes on its own model;
    * at the cap, or when this call would pass it: `stop` is "Held: … is spent.", so the step
      fails at once and nothing reaches the provider;
    * past what a budget lets one run spend (`per_run`) or a loop go around (`per_loop`): `stop`
      says which, whatever the budget itself has left.

  A call that goes holds its worst case until its usage row is kept
  (`MishkaAutomation.AI.Hooks.BudgetGate.Release`) or, in any case, until the call ends
  (`MishkaAutomation.AI.Call`). A killed call's hold counts for as long as the call could have
  taken, then for nothing: twice its provider's `timeout`, or the longest try of a step
  (`MishkaAutomation.Engine.Limits`) for a stream, whose timeout is the wait for its next piece.
  A fallback passes the gate as a call of its own, and so does each new try of a failed call.

  ## Events

    * `"automation:budget:held"` and `"automation:budget:near"` (`MishkaAutomation.Events`), with
      `%{budget:, site_id:, spent:, share:}`, the first time a budget stops a call or reaches its
      line in its period, once for all nodes: the same transaction marks the budget as told
      (`MishkaAutomation.Budget :told`, one query then). A changed budget is told of again.
      With each, the people of the budget hear it in the bell (`MishkaAutomation.Spend.Alert`).

  ## Telemetry

    * `[:mishka_cms, :automation_budget, :checked]` for each call: measurements `:budgets` (how
      many applied) and `:worst` (dollars, a float); metadata `:site_id`, `:run_id`,
      `:workflow_id`, `:decision` (`:go`, `:near`, `:cheaper`, `:stop`, `:per_run`, `:per_loop`), and the tightest
      budget's `:budget_id`, `:scope`, `:period` and `:share` (nil when none applied).
    * `[:mishka_cms, :automation_budget, :held]` and `[:mishka_cms, :automation_budget, :near]`
      with the events above, measurement `:share`, metadata `:site_id`, `:budget_id`, `:scope`,
      `:period`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:ai:before_call", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.{Job, Provider}
  alias MishkaAutomation.{Budget, Events, ModelProvider, Plugins, Spend, SpendHold}
  alias MishkaAutomation.Engine.Limits
  alias MishkaAutomation.Spend.{Alert, Gate, InFlight}
  alias MishkaAutomation.Spend.Page, as: Money
  alias MishkaInstaller.Event.Hook, as: Installer

  @checked [:mishka_cms, :automation_budget, :checked]
  @told %{
    held: [:mishka_cms, :automation_budget, :held],
    near: [:mishka_cms, :automation_budget, :near]
  }

  @moments %{stop: :held, near: :near, cheaper: :near}
  @told_for %{held: :held_told_for, near: :near_told_for}

  @doc "The telemetry event of each call the gate checked, see the moduledoc."
  @spec checked_event() :: [atom()]
  def checked_event, do: @checked

  @doc "The telemetry event of a budget held (`:held`) or at its line (`:near`)."
  @spec told_event(:held | :near) :: [atom()]
  def told_event(moment), do: @told[moment]

  @impl true
  def call(%{stop: stop} = data) when is_binary(stop) and stop != "", do: {:reply, data}

  def call(%{request: request} = data) do
    InFlight.release()
    worst = worst(data)

    {:ok, %{decision: decision, tightest: tightest} = decided} =
      Ash.transact([Budget, SpendHold], fn -> data |> subject() |> decided(worst, data) end)

    checked(decided, request, worst)
    tell(decided, request.site_id)
    answered({decision, tightest}, data)
  end

  defp subject(%{request: request, site_id: site_id, provider: provider}),
    do: %{
      site_id: site_id,
      project_id: request.project_id,
      workflow_id: request.workflow_id,
      person_id: person(request),
      run_id: request.run_id,
      provider_id: provider.id
    }

  defp person(%{started_by_kind: :person, actor_id: id}), do: id
  defp person(_request), do: nil

  defp decided(subject, worst, data) do
    case Spend.applies(subject, lock: true) do
      [] -> %{decision: :go, tightest: nil, budgets: 0, told: nil}
      budgets -> decided(budgets, subject, worst, data)
    end
  end

  defp decided(budgets, %{site_id: site_id} = subject, worst, data) do
    holds = InFlight.held(site_id)
    spent = Spend.spent(site_id, budgets)

    lines =
      Enum.map(
        budgets,
        &%{budget: &1, spent: Decimal.add(spent[&1.id], InFlight.against(holds, &1))}
      )

    {decision, tightest} =
      case Gate.run_limit(budgets, of_run(budgets, subject, holds, worst, data)) do
        nil -> Gate.decide(lines, worst, cheaper?: cheaper?(data))
        {limit, budget} -> {limit, %{budget: budget, spent: spent[budget.id], share: nil}}
      end

    taken(decision, subject, worst, data)

    %{
      decision: decision,
      tightest: tightest,
      budgets: length(budgets),
      told: first(@moments[decision], tightest, site_id)
    }
  end

  # What the call's run is at with this call: how many times its step was reached, and what the run
  # spends with it, read only when a budget says what one run may spend.
  defp of_run(budgets, %{run_id: run_id, site_id: site_id}, holds, worst, %{request: request}) do
    spent =
      if is_binary(run_id) and Enum.any?(budgets, & &1.per_run),
        do:
          site_id
          |> Spend.spent_by_run(run_id)
          |> Decimal.add(InFlight.of_run(holds, run_id))
          |> Decimal.add(worst)

    %{visit: request.visit, after: spent}
  end

  defp taken(stop, _subject, _worst, _data) when stop in [:stop, :per_run, :per_loop], do: :ok
  defp taken(_goes, subject, worst, data), do: InFlight.hold(subject, worst, until(data))

  # The budget's row is locked, so of all the calls of its period, on any node, one is the first.
  defp first(nil, _tightest, _site_id), do: nil

  defp first(moment, %{budget: budget}, site_id) do
    period = Spend.days(site_id, {budget.period, Spend.today(site_id)}).first
    field = @told_for[moment]

    case Map.fetch!(budget, field) do
      ^period ->
        nil

      _another_or_none ->
        budget
        |> Ash.Changeset.for_update(:told, %{field => period},
          tenant: site_id,
          context: %{private: %{ash_oban?: true}}
        )
        |> Ash.update!()

        moment
    end
  end

  defp answered({:stop, tightest}, data) do
    stopped = Map.put(data, :stop, held(tightest.budget))
    {:reply, :halt, stopped}
  end

  defp answered({limit, %{budget: budget}}, data) when limit in [:per_run, :per_loop] do
    stopped = Map.put(data, :stop, over(limit, budget))
    {:reply, :halt, stopped}
  end

  defp answered({:cheaper, tightest}, data) do
    moved = Map.put(data, :fall_back, %{why: :budget, said: cheaper(tightest)})
    {:reply, moved}
  end

  defp answered(_go_or_near, data), do: {:reply, data}

  ## The worst case

  defp worst(%{request: request, provider: provider, model: model} = data) do
    %{cost: cost, limits: limits} = provider |> spec(model) |> Spend.listing()

    most =
      Provider.most_tokens(
        request.max_tokens,
        abilities(provider, model),
        data[:effort],
        provider.wire
      )

    prices = %{
      input: model.price_in || cost[:input],
      output: model.price_out || cost[:output],
      cache_write: cost[:cache_write]
    }

    out = out(most, limits, provider.wire)

    tokens =
      [request.system | Enum.map(request.messages || [], & &1.content)]
      |> Kernel.++(Enum.flat_map(request.context || [], &said/1))
      |> Enum.reduce(0, &(byte_size(&1 || "") + &2))
      |> Kernel.+(tools_bytes(request.tools, provider.wire))
      |> Gate.tokens()

    data
    |> Map.get(:server_fallback, [])
    |> Enum.map(fn id -> Gate.worst(tokens, out, listed(id)) end)
    |> Enum.reduce(Decimal.new(0), &Decimal.max/2)
    |> Decimal.add(Gate.worst(tokens, out, prices))
  end

  defp listed(id) do
    %{cost: cost} = id |> Provider.messages_spec() |> Spend.listing()
    Map.merge(%{input: nil, output: nil, cache_write: nil}, cost)
  end

  defp abilities(provider, model) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} ->
        Provider.model_abilities(plugin, ModelProvider.as_map(provider), model.model_id)

      :error ->
        %{}
    end
  end

  # The model the call sends, as its provider plugin names it (no query); none when no plugin
  # answers for the provider, and the call then fails before it is sent.
  defp spec(provider, model) do
    case Provider.fetch(provider.kind) do
      {:ok, plugin} -> plugin.spec(ModelProvider.as_map(provider), model.model_id)
      :error -> nil
    end
  end

  # The words of one message of a conversation (an agent's turn): its text parts, and the
  # arguments of its tool calls.
  defp said(%{content: content} = message) do
    texts = for %{text: text} when is_binary(text) <- List.wrap(content), do: text
    calls = for call <- List.wrap(Map.get(message, :tool_calls)), do: arguments(call)
    texts ++ calls
  end

  defp said(_message), do: []

  defp arguments(%{function: %{arguments: arguments}}) when is_binary(arguments), do: arguments
  defp arguments(%{arguments: arguments}) when is_binary(arguments), do: arguments
  defp arguments(_call), do: ""

  defp tools_bytes(tools, wire),
    do: Enum.reduce(tools || [], 0, &(byte_size(tool_json(&1, wire)) + &2))

  defp tool_json(%ReqLLM.Tool{} = tool, :anthropic),
    do: tool |> ReqLLM.Tool.to_schema(:anthropic) |> JSON.encode!()

  defp tool_json(%ReqLLM.Tool{} = tool, _wire),
    do: tool |> ReqLLM.Tool.to_schema(:openai) |> JSON.encode!()

  defp tool_json(tool, _wire), do: inspect(tool, limit: :infinity, printable_limit: :infinity)

  defp out(max_tokens, _limits, _wire) when is_integer(max_tokens), do: max_tokens
  defp out(nil, %{output: limit}, _wire) when is_integer(limit) and limit > 0, do: limit
  defp out(nil, _limits, :anthropic), do: 1024
  defp out(nil, _limits, _wire), do: 4096

  # The longest the call may still be in flight, in milliseconds: a stream may go on for as long as
  # its pieces come, so only the step's own time ends it; any other call waits its provider's
  # timeout, twice for a key that was over its limit.
  defp until(%{provider: provider} = data) do
    timeout = ModelProvider.limits(provider)["timeout"] * 2_000

    case data[:kind] do
      kind when kind in [:stream, :turn] -> max(timeout, Limits.get().attempt_max * 1000)
      _answered_at_once -> timeout
    end
  end

  defp cheaper?(%{fallback: nil}), do: false

  defp cheaper?(%{job: job}) when is_binary(job) do
    case Job.fetch(job) do
      {:ok, module} -> Plugins.values(module).cheaper_at_warning == true
      :error -> false
    end
  end

  defp cheaper?(_data), do: false

  ## What it says

  defp held(budget),
    do: plain("default", gettext_noop("Held: {$budget} is spent."), budget: named(budget))

  defp over(:per_run, budget),
    do:
      plain(
        "default",
        gettext_noop(
          "Stopped: one run may spend {$cap} at most under {$budget}, and this call could pass it."
        ),
        cap: Money.money(budget.per_run),
        budget: named(budget)
      )

  defp over(:per_loop, budget),
    do:
      plain(
        "default",
        gettext_noop(
          ".input {$count :number}\n.match $count\none {{Stopped: a loop may go around once at most under {$budget}.}}\n* {{Stopped: a loop may go around {$count} times at most under {$budget}.}}"
        ),
        count: budget.per_loop,
        budget: named(budget)
      )

  defp cheaper(%{budget: budget, share: share}),
    do:
      plain("default", gettext_noop("The cheaper model was used: {$budget} is at {$share}%."),
        budget: named(budget),
        share: share
      )

  defp named(%{scope: scope, period: period}), do: plain("default", phrase(scope, period), [])

  defp phrase(:site, :month), do: gettext_noop("the site's budget of the month")
  defp phrase(:site, :day), do: gettext_noop("the site's budget of the day")
  defp phrase(:project, :month), do: gettext_noop("this project's budget of the month")
  defp phrase(:project, :day), do: gettext_noop("this project's budget of the day")
  defp phrase(:workflow, :month), do: gettext_noop("this workflow's budget of the month")
  defp phrase(:workflow, :day), do: gettext_noop("this workflow's budget of the day")
  defp phrase(:team, :month), do: gettext_noop("this team's budget of the month")
  defp phrase(:team, :day), do: gettext_noop("this team's budget of the day")
  defp phrase(:person, :month), do: gettext_noop("this person's budget of the month")
  defp phrase(:person, :day), do: gettext_noop("this person's budget of the day")

  ## What it tells

  defp checked(%{decision: decision, tightest: tightest, budgets: budgets}, request, worst) do
    :telemetry.execute(
      @checked,
      %{budgets: budgets, worst: Decimal.to_float(worst)},
      Map.merge(
        %{
          site_id: request.site_id,
          run_id: request.run_id,
          workflow_id: request.workflow_id,
          decision: decision
        },
        tightest_meta(tightest)
      )
    )
  end

  defp tightest_meta(nil), do: %{budget_id: nil, scope: nil, period: nil, share: nil}

  defp tightest_meta(%{budget: budget, share: share}),
    do: %{budget_id: budget.id, scope: budget.scope, period: budget.period, share: share}

  defp tell(%{told: nil}, _site_id), do: :ok

  defp tell(%{told: moment, tightest: %{budget: budget} = tightest}, site_id) do
    :telemetry.execute(@told[moment], %{share: tightest.share}, %{
      site_id: site_id,
      budget_id: budget.id,
      scope: budget.scope,
      period: budget.period
    })

    data = %{budget: budget, site_id: site_id, spent: tightest.spent, share: tightest.share}
    Alert.tell(moment, data)
    fire(moment, data)
  end

  defp fire(:held, data) do
    Installer.call(Events.budget_held(), data)
    :ok
  end

  defp fire(:near, data) do
    Installer.call(Events.budget_near(), data)
    :ok
  end

  defmodule Release do
    @moduledoc """
    Lets a call's hold on its budgets go (`MishkaAutomation.Spend.InFlight.release/0`) once its
    usage row is kept: a plugin on `"automation:spend:recorded"`, which runs in the process that
    made the call, right after the row's write, so its cost is counted by the day lines from then
    on instead.
    """

    use MishkaInstaller.Event.Hook, event: "automation:spend:recorded"

    @impl true
    def call(data) do
      MishkaAutomation.Spend.InFlight.release()
      {:reply, data}
    end
  end
end
