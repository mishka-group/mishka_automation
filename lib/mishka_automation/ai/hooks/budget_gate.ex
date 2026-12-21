# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.BudgetGate do
  @moduledoc """
  The budget gate (#258): a plugin on `"automation:ai:before_call"`, so every model call, a step's
  or a turn of an agent's, is checked before it is sent, and nothing else is.

  For one call it reads every budget the call counts against (`MishkaAutomation.Spend.applies/1`:
  the site's, its project's, its workflow's and its person's, for the day and the month) and what
  each spent in its period (`MishkaAutomation.Spend.spent/2`): two queries, one when no budget
  applies. It adds what the calls still in flight hold against each
  (`MishkaAutomation.Spend.InFlight`, no query) and the call's worst case
  (`MishkaAutomation.Spend.Gate.worst/3`):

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
    * at the warning line, when the budget, the job (`cheaper_at_warning` of
      `MishkaAutomation.AI.Job`) and the workflow's budget allow it and the job has a fallback:
      the call moves to the fallback (`fall_back:`), and its answer says "The cheaper model was
      used: … is at n%" in `fell_back.said`, for the step's log; else it goes on its own model;
    * at the cap, or when this call would pass it: `stop` is "Held: … is spent.", so the step
      fails at once and nothing reaches the provider.

  A call that goes holds its worst case until its usage row is kept
  (`MishkaAutomation.AI.Hooks.BudgetGate.Release`) or, in any case, until the call ends
  (`MishkaAutomation.AI.Call`), so calls sent at once near a cap cannot pass it together on one
  node. A fallback passes the gate as a call of its own, and so does each new try of a failed
  call.

  ## Events

    * `"automation:budget:held"` and `"automation:budget:near"` (`MishkaAutomation.Events`), with
      `%{budget:, site_id:, spent:, share:}`, the first time a budget stops a call or reaches its
      line in its period, on each node.

  ## Telemetry

    * `[:mishka_cms, :automation_budget, :checked]` for each call: measurements `:budgets` (how
      many applied) and `:worst` (dollars, a float); metadata `:site_id`, `:run_id`,
      `:workflow_id`, `:decision` (`:go`, `:near`, `:cheaper`, `:stop`), and the tightest
      budget's `:budget_id`, `:scope`, `:period` and `:share` (nil when none applied).
    * `[:mishka_cms, :automation_budget, :held]` and `[:mishka_cms, :automation_budget, :near]`
      with the events above, measurement `:share`, metadata `:site_id`, `:budget_id`, `:scope`,
      `:period`.
  """

  use MishkaInstaller.Event.Hook, event: "automation:ai:before_call", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.{Job, Provider}
  alias MishkaAutomation.{Events, ModelProvider, Plugins, Spend}
  alias MishkaAutomation.Spend.{Gate, InFlight}
  alias MishkaInstaller.Event.Hook, as: Installer

  @checked [:mishka_cms, :automation_budget, :checked]
  @told %{
    held: [:mishka_cms, :automation_budget, :held],
    near: [:mishka_cms, :automation_budget, :near]
  }

  @doc "The telemetry event of each call the gate checked, see the moduledoc."
  @spec checked_event() :: [atom()]
  def checked_event, do: @checked

  @doc "The telemetry event of a budget held (`:held`) or at its line (`:near`)."
  @spec told_event(:held | :near) :: [atom()]
  def told_event(moment), do: @told[moment]

  @impl true
  def call(%{stop: stop} = data) when is_binary(stop) and stop != "", do: {:reply, data}

  def call(%{request: request} = data) do
    data
    |> subject()
    |> Spend.applies()
    |> checked(data, request)
  end

  defp subject(%{request: request, site_id: site_id}),
    do: %{
      site_id: site_id,
      project_id: request.project_id,
      workflow_id: request.workflow_id,
      person_id: person(request)
    }

  defp person(%{started_by_kind: :person, actor_id: id}), do: id
  defp person(_request), do: nil

  defp checked([], data, request) do
    told(:go, nil, request, 0, Decimal.new(0))
    {:reply, data}
  end

  defp checked(budgets, data, request) do
    worst = worst(data)
    spent = Spend.spent(request.site_id, budgets)
    ids = Enum.map(budgets, & &1.id)
    opts = [cheaper?: cheaper?(data)]

    ids
    |> InFlight.reserve(worst, until(data.provider))
    |> then(&decided(budgets, spent, &1, worst, opts))
    |> tap(fn {decision, tightest} ->
      told(decision, tightest, request, length(budgets), worst)
    end)
    |> answered(data)
  end

  defp decided(budgets, spent, held, worst, opts) do
    budgets
    |> Enum.map(&%{budget: &1, spent: Decimal.add(spent[&1.id], held[&1.id])})
    |> Gate.decide(worst, opts)
  end

  defp answered({:stop, tightest}, data) do
    InFlight.release()
    held = Map.put(data, :stop, held(tightest.budget))
    {:reply, :halt, held}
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

  # A call waits at most its provider's timeout for each key it tries and once more for its
  # fallback: twice the timeout bounds a hold whose call ended without a usage row.
  defp until(provider), do: ModelProvider.limits(provider)["timeout"] * 2_000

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

  defp told(decision, tightest, request, budgets, worst) do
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

    once(decision, tightest, request.site_id)
  end

  defp tightest_meta(nil), do: %{budget_id: nil, scope: nil, period: nil, share: nil}

  defp tightest_meta(%{budget: budget, share: share}),
    do: %{budget_id: budget.id, scope: budget.scope, period: budget.period, share: share}

  defp once(:stop, tightest, site_id), do: tell(:held, tightest, site_id)

  defp once(decision, tightest, site_id) when decision in [:near, :cheaper],
    do: tell(:near, tightest, site_id)

  defp once(_go, _tightest, _site_id), do: :ok

  defp tell(moment, %{budget: budget} = tightest, site_id) do
    first = Spend.days(site_id, {budget.period, Spend.today(site_id)}).first

    case InFlight.once?({moment, budget.id}, first) do
      true ->
        :telemetry.execute(@told[moment], %{share: tightest.share}, %{
          site_id: site_id,
          budget_id: budget.id,
          scope: budget.scope,
          period: budget.period
        })

        fire(moment, %{
          budget: budget,
          site_id: site_id,
          spent: tightest.spent,
          share: tightest.share
        })

      false ->
        :ok
    end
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
