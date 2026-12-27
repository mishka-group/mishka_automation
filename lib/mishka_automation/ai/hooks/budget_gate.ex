# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.BudgetGate do
  @moduledoc """
  The budget gate (#258): a plugin on `"automation:ai:before_call"`, so every model call, a step's,
  a turn of an agent's or Knowledge's embed or rerank, is checked before it is sent, and nothing
  else is.

  For one call it reads, in one short transaction:

    1. every budget the call counts against, locked until the transaction ends
       (`MishkaAutomation.Spend.applies/2`: the site's, its project's, its workflow's and its
       person's, for the day and the month);
    2. what the calls still in flight hold against each (`MishkaAutomation.Spend.InFlight`);
    3. what each spent in its period (`MishkaAutomation.Spend.spent/2`), read after the holds: a
       call that ends in between is counted twice for a moment, never not at all;
    4. and, for a call that goes, writes its own hold.

  Four queries, one when no budget applies, one more when a budget says what one run may spend
  (`per_run`: what the run spent already), two more when a group of the workflow has a budget (its
  run's lock and what its groups spent), and one to let the hold go. Calls that share a
  budget pass these one after another, on any number of nodes, so each sees every hold taken
  before it and none passes a cap together with another. The lock is never held while the model
  is asked.

  What a call holds is its worst case (`MishkaAutomation.AI.WorstCase`), worked out before the
  transaction. A model with no price anywhere counts as zero: a budget holds back nothing for it.
  `MishkaAutomation.Spend.Gate` decides on the tightest budget:

    * on track: the call goes;
    * at the warning line, when the budget (`at_limit: :cheaper`), the job (`cheaper_at_warning`
      of `MishkaAutomation.AI.Job`) and the workflow's budget allow it and the job has a fallback:
      the call moves to the fallback (`fall_back:`), and its answer says "The cheaper model was
      used: … is at n%" in `fell_back.said`, for the step's log; else it goes on its own model;
    * at the cap, or when this call would pass it: `stop` is "Held: … is spent." and nothing
      reaches the provider. `hold` names what holds it (`%{id:, amount:, said:}`: the budget's id,
      the call's worst case, the sentence), so a step of a run can wait for room
      (`MishkaAutomation.AI.Step`, #287);
    * a call that alone could cost more than the whole cap could go in no period: `stop` says so
      ("Stopped: …"), with no `hold`;
    * past what a budget lets one run spend (`per_run`) or a loop go around (`per_loop`): `stop`
      says which, whatever the budget itself has left;
    * past the budget of a group of the workflow its step sits in, or of a group around that one
      (`MishkaAutomation.Spend.GroupCap`): `stop` names the group ("Stopped: …"), with no `hold`,
      since neither a new period nor a raised budget gives the run more room in it.

  After the budgets it reads the provider's own monthly cap, when it has one
  (`MishkaAutomation.Spend.ProviderCap`, two queries more). A call that would pass it does what the
  provider's Limits say (`at_cap`):

    * `fallback`: it moves to the job's fallback when that is usable and fits under the budgets and
      under its own provider's cap, and says so in `fell_back.said`; else it stops;
    * `stop` and `ask`: `stop` is "Held: Anthropic's cap of the month is reached."; with `ask` it
      names its `hold` as a budget does (the provider's id), since a card's yes may raise the cap.

  A site that switched Budget off on Settings (`MishkaAutomation.Settings.Installed.budget_on?/1`,
  from memory) has no call held and nothing read; its calls' costs are still kept.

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
      (`MishkaAutomation.Spend.Told`, one query then).

  ## Telemetry

    * `[:mishka_cms, :automation_budget, :checked]` for each call: measurements `:budgets` (how
      many applied) and `:worst` (dollars, a float); metadata `:site_id`, `:run_id`,
      `:workflow_id`, `:decision` (`:go`, `:near`, `:cheaper`, `:stop`, `:too_big` (more than
      the whole cap), `:per_run`, `:per_loop`, `:per_group` (a group's budget), `:capped` and `:moved` at the provider's cap), and the tightest
      budget's `:budget_id`, `:scope`, `:period` and `:share` (nil when none applied, and for
      `:per_group`, whose `:group` is the group's key).
    * `[:mishka_cms, :automation_budget, :held]` and `[:mishka_cms, :automation_budget, :near]`
      with the events above (`MishkaAutomation.Spend.Told.event/1`).
    * `[:mishka_cms, :automation_provider, :capped]` (`capped_event/0`) the first time in a month a
      provider's cap stops a call, once for all nodes, metadata `:site_id`, `:provider_id` and
      `:at_cap`. The site's people hear it in the bell (`MishkaAutomation.Spend.Alert.capped/2`).
  """

  use MishkaInstaller.Event.Hook, event: "automation:ai:before_call", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.{Job, Models, WorstCase}
  alias MishkaAutomation.{Budget, ModelProvider, Plugins, Spend, SpendHold}
  alias MishkaAutomation.Engine.Limits
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.Spend.{Alert, Gate, GroupCap, InFlight, ProviderCap, Told}
  alias MishkaAutomation.Spend.Page, as: Money

  @checked [:mishka_cms, :automation_budget, :checked]
  @capped [:mishka_cms, :automation_provider, :capped]
  @stops [:stop, :too_big, :per_run, :per_loop, :per_group, :capped]
  @moments %{stop: :held, near: :near, cheaper: :near}

  @doc "The telemetry event of each call the gate checked, see the moduledoc."
  @spec checked_event() :: [atom()]
  def checked_event, do: @checked

  @doc "The telemetry event of a provider's cap reached, once a month."
  @spec capped_event() :: [atom()]
  def capped_event, do: @capped

  @impl true
  def call(%{stop: stop} = data) when is_binary(stop) and stop != "", do: {:reply, data}

  def call(%{site_id: site_id} = data) do
    InFlight.release()
    if Installed.budget_on?(site_id), do: gated(data), else: {:reply, data}
  end

  defp gated(%{request: request} = data) do
    worst = %{own: WorstCase.of(data), fallback: fallback_worst(data)}

    {:ok, %{decision: decision} = decided} =
      Ash.transact([Budget, ModelProvider, SpendHold], fn ->
        data |> subject() |> decided(worst, data)
      end)

    checked(decided, request, worst.own)
    tell(decided, request)
    answered(decision, Map.put(decided, :worst, worst.own), data)
  end

  defp subject(%{request: request, site_id: site_id, provider: provider}),
    do: %{
      site_id: site_id,
      project_id: request.project_id,
      workflow_id: request.workflow_id,
      person_id: person(request),
      run_id: request.run_id,
      groups: GroupCap.keys(request.group_budgets),
      provider_id: provider.id
    }

  defp person(%{trial?: true}), do: nil
  defp person(%{started_by_kind: :person, actor_id: id}), do: id
  defp person(_request), do: nil

  # The worst case on the job's fallback; nil when the call cannot move to it: it has none that
  # this run may use, or neither the job at a budget's line nor the provider at its cap moves it.
  defp fallback_worst(%{fallback: nil}), do: nil

  defp fallback_worst(%{fallback: fallback, request: request, provider: provider} = data) do
    moves? =
      cheaper?(data) or (ProviderCap.cap(provider) && ProviderCap.at_cap(provider) == :fallback)

    if moves? && Models.usable?(fallback, attended: request.attended?),
      do:
        data
        |> Map.merge(%{
          model: fallback,
          provider: fallback.provider,
          server_fallback: data[:fallback_server_fallback] || []
        })
        |> WorstCase.of()
  end

  defp decided(%{site_id: site_id} = subject, worst, data) do
    budgets = Spend.applies(subject, lock: true)
    capped = ProviderCap.lock(site_id, providers(data, worst))
    grouped = GroupCap.lock(subject.run_id, data.request.group_budgets)

    case {budgets, capped, grouped} do
      {[], [], []} -> %{decision: :go, tightest: nil, provider: nil, budgets: 0, told: nil}
      _to_check -> decided(budgets, capped, grouped, subject, worst, data)
    end
  end

  defp providers(%{provider: provider}, %{fallback: nil}), do: [provider]
  defp providers(%{provider: own, fallback: %{provider: other}}, _worst), do: [own, other]

  defp decided(budgets, capped, grouped, %{site_id: site_id} = subject, worst, data) do
    holds = InFlight.held(site_id)
    spent = Spend.spent(site_id, budgets)
    caps = ProviderCap.standing(site_id, capped, holds)

    lines =
      Enum.map(
        budgets,
        &%{budget: &1, spent: Decimal.add(spent[&1.id], InFlight.against(holds, &1))}
      )

    groups = GroupCap.standing(site_id, subject.run_id, grouped, holds)

    {decision, tightest} =
      with nil <- Gate.run_limit(budgets, of_run(budgets, subject, holds, worst.own, data)),
           nil <- GroupCap.passed(groups, worst.own) do
        way(lines, caps, worst, data)
      else
        {limit, budget} -> {limit, %{budget: budget, spent: spent[budget.id], share: nil}}
        %{group: _key} = group -> {:per_group, %{group: group}}
      end

    taken(decision, subject, worst, data)

    told(%{
      decision: decision,
      tightest: tightest,
      provider: get_in(caps, [data.provider.id, :provider]),
      budgets: length(budgets),
      told: nil
    })
  end

  # The budgets first, then the provider's cap. A call moves to the job's fallback only when the
  # fallback fits under both.
  defp way(lines, caps, worst, %{provider: %{id: id}} = data) do
    fits? = fallback_fits?(lines, caps, worst.fallback, data)

    case Gate.decide(lines, worst.own, cheaper?: fits? and cheaper?(data)) do
      {decision, tightest} when decision in [:stop, :too_big, :cheaper] ->
        {decision, tightest}

      {goes, tightest} ->
        cond do
          ProviderCap.fits?(caps, id, worst.own) -> {goes, tightest}
          fits? and ProviderCap.at_cap(caps[id].provider) == :fallback -> {:moved, tightest}
          true -> {:capped, tightest}
        end
    end
  end

  defp fallback_fits?(_lines, _caps, nil, _data), do: false

  defp fallback_fits?(lines, caps, worst, %{fallback: %{provider: %{id: id}}}) do
    {decision, _tightest} = Gate.decide(lines, worst, [])
    decision not in [:stop, :too_big] and ProviderCap.fits?(caps, id, worst)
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

  defp taken(stop, _subject, _worst, _data) when stop in @stops, do: :ok

  defp taken(moved, subject, worst, %{fallback: %{provider: provider}} = data)
       when moved in [:cheaper, :moved],
       do:
         subject
         |> Map.put(:provider_id, provider.id)
         |> InFlight.hold(worst.fallback, until(%{data | provider: provider}))

  defp taken(_goes, subject, worst, data), do: InFlight.hold(subject, worst.own, until(data))

  # Whether this call is the first of its period to stop at the budget or the cap, or to reach the
  # budget's line.
  defp told(%{decision: :capped, provider: provider} = decided),
    do: %{decided | told: if(ProviderCap.first_this_month?(provider), do: :capped)}

  defp told(%{decision: decision, tightest: tightest} = decided),
    do: %{decided | told: first(@moments[decision], tightest)}

  defp first(nil, _tightest), do: nil
  defp first(moment, %{budget: budget}), do: if(Told.mark(moment, budget), do: moment)

  defp answered(:stop, %{tightest: %{budget: budget}, worst: worst}, data),
    do: held(data, budget.id, worst, Gate.said(budget))

  defp answered(:too_big, %{tightest: %{budget: budget}, worst: worst}, data),
    do: stopped(data, Gate.too_big(Gate.named(budget), worst, budget.cap), %{"id" => budget.id})

  defp answered(:capped, %{provider: provider, worst: worst}, data) do
    cap = ProviderCap.cap(provider)

    cond do
      Decimal.gt?(worst, cap) ->
        stopped(data, Gate.too_big(ProviderCap.named(provider), worst, cap), %{
          "id" => provider.id
        })

      ProviderCap.at_cap(provider) == :ask ->
        held(data, provider.id, worst, ProviderCap.said(provider))

      true ->
        stopped(data, ProviderCap.said(provider), %{"id" => provider.id})
    end
  end

  defp answered(limit, %{tightest: %{budget: budget}}, data) when limit in [:per_run, :per_loop],
    do: stopped(data, over(limit, budget), %{"id" => budget.id, "field" => to_string(limit)})

  defp answered(:per_group, %{tightest: %{group: group}, worst: worst}, data),
    do: stopped(data, GroupCap.said(group, worst), %{"group" => group.group})

  defp answered(:cheaper, %{tightest: tightest}, data),
    do: moved(data, :budget, cheaper(tightest))

  defp answered(:moved, %{provider: provider}, data),
    do: moved(data, :provider_cap, ProviderCap.moved(provider))

  defp answered(_go_or_near, _decided, data), do: {:reply, data}

  defp stopped(data, said, by),
    do: {:reply, :halt, Map.merge(data, %{stop: said, call_stopped_by: by})}

  defp held(data, id, worst, said),
    do:
      data
      |> Map.put(:hold, %{id: id, amount: worst, said: said})
      |> stopped(said, %{"id" => id})

  defp moved(data, why, said), do: {:reply, Map.put(data, :fall_back, %{why: why, said: said})}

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

  defp over(:per_run, budget),
    do:
      plain(
        "default",
        gettext_noop(
          "Stopped: one run may spend {$cap} at most under {$budget}, and this call could pass it. Raise \"At most, for one run\" in that budget, or use a cheaper model."
        ),
        cap: Money.money(budget.per_run),
        budget: Gate.named(budget)
      )

  defp over(:per_loop, budget),
    do:
      plain(
        "default",
        gettext_noop(
          ~s|.input {$count :number}\n.match $count\none {{Stopped: a loop may go around once at most under {$budget}. Raise "A loop may go around at most" in that budget, or let the loop end sooner.}}\n* {{Stopped: a loop may go around {$count} times at most under {$budget}. Raise "A loop may go around at most" in that budget, or let the loop end sooner.}}|
        ),
        count: budget.per_loop,
        budget: Gate.named(budget)
      )

  defp cheaper(%{budget: budget, share: share}),
    do:
      plain("default", gettext_noop("The cheaper model was used: {$budget} is at {$share}%."),
        budget: Gate.named(budget),
        share: share
      )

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

  defp tightest_meta(%{group: %{group: key}}),
    do: Map.put(tightest_meta(nil), :group, key)

  defp tightest_meta(%{budget: budget, share: share}),
    do: %{budget_id: budget.id, scope: budget.scope, period: budget.period, share: share}

  defp tell(%{told: nil}, _request), do: :ok

  defp tell(%{told: :capped, provider: provider}, request) do
    :telemetry.execute(@capped, %{count: 1}, %{
      site_id: request.site_id,
      provider_id: provider.id,
      at_cap: ProviderCap.at_cap(provider)
    })

    Alert.capped(provider, request.workflow_id)
  end

  defp tell(%{told: moment, tightest: tightest}, %{site_id: site_id}),
    do:
      Told.tell(
        moment,
        tightest |> Map.take([:budget, :spent, :share]) |> Map.put(:site_id, site_id)
      )

  defmodule Release do
    @moduledoc """
    Once a call's usage row is kept, lets its hold on its budgets go
    (`MishkaAutomation.Spend.InFlight.release/0`), since the day lines count its cost from then on,
    and tells of the budgets its cost brought to their cap (`MishkaAutomation.Spend.Told.reached/1`,
    one query): a plugin on `"automation:spend:recorded"`, which runs in the process that made the
    call, right after the row's write.
    """

    use MishkaInstaller.Event.Hook, event: "automation:spend:recorded"

    @impl true
    def call(%{usage: usage} = data) do
      MishkaAutomation.Spend.InFlight.release()
      MishkaAutomation.Spend.Told.reached(usage)
      {:reply, data}
    end
  end
end
