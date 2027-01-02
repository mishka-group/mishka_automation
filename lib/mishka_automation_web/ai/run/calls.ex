# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Run.Calls do
  @moduledoc """
  What an AI step adds to One run's costs (#266), as `automation.run` parts
  (`MishkaAutomation.AI.Hooks.RunPage`):

    * `calls/1`, a `:panel` part of the area `cost`, drawn under the Cost tab's tiles: one row for
      each model call of the step, named by what it was for: each candidate and the judge of an
      `ai.compare`, each turn of an `ai.agent`, the calls of any other AI step in order; with its
      model, when it answered, its tokens and its cost ("no price" for a model with no known price), and "Show
      more" past the first page. With no call it says why: not reached yet, written down in the
      sandbox, or held by a budget;
    * `cheaper/1`, a `:fact` part: "The cheaper model was used" with its reason, once for each
      reason the run's steps kept (`fell_back` in a step's output), else how many calls the
      fallback model answered.

  No query here: the page reads the calls (`MishkaAutomation.Spend.Page.step/5`) and its run.
  """

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Plugins, SiteClock}
  alias MishkaAutomation.Spend.{Cut, Gate}
  alias MishkaAutomationWeb.Components
  alias MishkaAutomationWeb.Run.Costs
  alias MishkaAutomationWeb.Run.Words, as: RunWords

  @shown 3

  ## The calls of a step

  attr(:part, :any, default: nil)
  attr(:record, :map, required: true, doc: "the Cost tab's record, with its read `sums`")
  attr(:context, :map, default: %{})

  @doc "The model calls of the step the record shows (see the moduledoc)."
  def calls(assigns) do
    %{sums: sums, step: step} = assigns.record
    output = output(step)

    assigns =
      assign(assigns,
        ai?: ai?(step.type),
        rows: rows(sums.calls, step.type, output),
        more?: sums.more?,
        none: none(sums, step),
        left_out: List.wrap(output["left_out"])
      )

    ~H"""
    <div :if={@ai?} class="mt-3.5" data-testid="run-calls">
      <p
        :if={@none}
        class={[
          "m-0 text-[12.5px] font-medium",
          (@none.key == "held" && "text-[#8a5a00]") || "text-[#6f6d68]"
        ]}
        data-testid={"run-calls-" <> @none.key}
      >
        {@none.text}
      </p>
      <ol :if={@rows != []} class="m-0 flex list-none flex-col gap-1.5 p-0">
        <li
          :for={row <- @rows}
          id={"run-call-" <> row.id}
          class="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-xl border border-[#f0efea] bg-[#faf9f6] px-3 py-2"
          data-testid="run-call"
        >
          <span class="flex min-w-0 flex-[1_1_200px] flex-wrap items-center gap-1.5">
            <span class="text-[12.5px] font-bold text-[#17161a]" data-testid="run-call-name">
              {row.name}
            </span>
            <Components.chip :for={chip <- row.chips} testid="run-call-chip">{chip}</Components.chip>
          </span>
          <span
            class={["min-w-0 truncate text-[11px] text-[#6f6d68]", Components.mono_font()]}
            title={row.model}
            data-testid="run-call-model"
          >
            {row.model}
          </span>
          <time
            :if={row.at}
            datetime={DateTime.to_iso8601(row.at)}
            title={SiteClock.full(row.at)}
            class="whitespace-nowrap text-[11px] text-[#6f6d68]"
            data-testid="run-call-at"
          >
            {RunWords.clock(row.at)}
          </time>
          <span
            class={["text-[11px] text-[#6f6d68]", Components.mono_font()]}
            data-testid="run-call-tokens"
          >
            {row.tokens}
          </span>
          <span
            class={[
              "ms-auto min-w-[64px] text-right text-[11.5px] font-semibold text-[#17161a]",
              Components.mono_font()
            ]}
            title={row.title}
            data-testid="run-call-cost"
          >
            {row.cost}
          </span>
        </li>
      </ol>
      <p
        :for={line <- @left_out}
        class="m-0 mt-1.5 text-[12px] font-medium text-[#a23a52]"
        data-testid="run-calls-left-out"
      >
        {line}
      </p>
      <Components.action_button
        :if={@more?}
        class="mt-2.5"
        phx-click="more_calls"
        data-testid="run-calls-more"
      >
        {gettext("Show more calls")}
      </Components.action_button>
    </div>
    """
  end

  defp ai?("ai." <> _step), do: true
  defp ai?(_type), do: false

  defp output(%{step_run: %{output: %{} = output}}), do: output
  defp output(_step), do: %{}

  @doc """
  Why a step made no model call, `%{key:, text:}`: `held` by a budget (with the gate's sentence),
  `sandbox` (its answer was only written down), or `none` yet; nil when it made one.
  """
  @spec none(map(), map()) :: %{key: String.t(), text: String.t()} | nil
  def none(%{model_calls: 0}, %{step_run: %{} = step_run}) do
    cond do
      Gate.stopped?(step_run) ->
        %{
          key: "held",
          text: gettext("The call was not sent, so it cost nothing. {$why}", why: step_run.error)
        }

      Map.get(step_run, :recorded) ->
        %{
          key: "sandbox",
          text:
            gettext("The sandbox wrote its answer down. No model was called, so it cost nothing.")
        }

      true ->
        no_call_yet()
    end
  end

  def none(%{model_calls: 0}, _step), do: no_call_yet()
  def none(_sums, _step), do: nil

  defp no_call_yet,
    do: %{key: "none", text: gettext("No model call yet. Each call shows here with its cost.")}

  @doc """
  The rows of `calls` (usage rows, oldest first) of a step of the type `type`: what each was for,
  its marks (another round or try, a try that broke off, a call that was cut, the fallback model, a refusal), its model,
  when it answered, its tokens and cost.
  """
  @spec rows([map()], String.t(), map()) :: [map()]
  def rows(calls, type, output) do
    calls
    |> Enum.with_index(1)
    |> Enum.map(fn {call, index} ->
      spent = spent(call)

      %{
        id: call.id,
        name: name(type, call, index),
        chips: chips(type, call, output),
        model: call.model,
        at: Map.get(call, :inserted_at),
        tokens: known(call, spent, &Costs.tokens/1),
        cost: known(call, spent, &Costs.text(&1, 4)),
        title: Costs.title(spent)
      }
    end)
  end

  # A call that was cut before its provider reported anything.
  defp known(call, %{tokens_in: 0, tokens_out: 0} = spent, said),
    do: if(cut?(call), do: gettext("not known"), else: said.(spent))

  defp known(_call, spent, said), do: said.(spent)

  defp cut?(%{key: key}), do: String.contains?(key, Cut.suffix())

  defp spent(call),
    do: %{
      model_calls: 1,
      tokens_in: Costs.all_in(call),
      cache_read: call.cache_read,
      tokens_out: call.tokens_out,
      cost: call.cost,
      unpriced_calls: if(call.cost_from in [:none, :partial], do: 1, else: 0)
    }

  defp name("ai.compare", %{job: "judge"}, _index), do: gettext("Judge")

  defp name("ai.compare", %{job: job}, _index) when is_binary(job),
    do: gettext("Candidate: {$job}", job: job_label(job))

  defp name("ai.compare", _call, _index), do: gettext("Candidate")

  defp name("ai.agent", %{turn: turn}, _index) when is_integer(turn),
    do: gettext("Turn {$number}", number: turn)

  defp name(_type, _call, index), do: gettext("Call {$number}", number: index)

  defp job_label(job) do
    case Plugins.fetch(:model_jobs, job) do
      {:ok, module} -> Gettext.gettext(MishkaCmsCore.Gettext, Plugins.values(module).label)
      :error -> job
    end
  end

  defp chips(type, call, output) do
    {key, broke?} = whole(call.key)
    {visit, attempt} = place(key)

    [
      letter(type, call, output),
      if(visit > 1, do: gettext("round {$n}", n: visit)),
      if(attempt > 1, do: gettext("try {$n}", n: attempt)),
      if(broke?, do: gettext("broke off")),
      if(cut?(call), do: gettext("cut")),
      if(call.fell_back, do: gettext("fallback model")),
      if(call.refused, do: gettext("refused"))
    ]
    |> Enum.reject(&is_nil/1)
  end

  # The letter the judge knew a candidate by, when one candidate alone answered on its model.
  defp letter("ai.compare", %{job: job, model: model}, %{"candidates" => candidates})
       when job != "judge" and is_list(candidates) do
    case Enum.filter(candidates, &(&1["model"] == model and is_binary(&1["letter"]))) do
      [%{"letter" => letter}] -> gettext("Answer {$letter}", letter: letter)
      _none_or_many -> nil
    end
  end

  defp letter(_type, _call, _output), do: nil

  # Beside the call that answered, `MishkaAutomation.AI.Call` keeps a try that broke off but was
  # billed (`<key>:try:<n>`) and an attempt the provider's own fallback took over
  # (`<key>:declined`, a refusal).
  defp whole(key) do
    key = key |> String.split(Cut.suffix()) |> hd()

    case String.split(key, [":try:", ":declined"]) do
      [_whole] -> {key, false}
      [whole, ""] -> {whole, false}
      [whole, _try] -> {whole, true}
    end
  end

  # A step's call is kept under `<scope>:<step>:<visit>:<attempt>:<turn>:<call>`
  # (`MishkaAutomation.Spend.key/6`), the scope of any length.
  defp place(key) do
    with [_call, _turn, attempt, visit | _step] <- key |> String.split(":") |> Enum.reverse(),
         {visit, ""} <- Integer.parse(visit),
         {attempt, ""} <- Integer.parse(attempt) do
      {visit, attempt}
    else
      _another_key -> {1, 1}
    end
  end

  ## The cheaper model

  attr(:part, :any, default: nil)
  attr(:record, :map, required: true)
  attr(:context, :map, default: %{})

  @doc "The lines of the run's Facts that say a cheaper or a fallback model was used."
  def cheaper(assigns) do
    assigns = assign(assigns, :lines, reasons(assigns.record))

    ~H"""
    <div
      :if={@lines != []}
      class="mt-3 flex flex-col gap-1 rounded-xl bg-[#fdf3dc] px-3 py-2.5 text-[12px] font-semibold text-[#8a5a00]"
      data-testid="run-cheaper"
    >
      <p :for={line <- @lines} class="m-0" data-testid="run-cheaper-line">{line}</p>
    </div>
    """
  end

  @doc "Whether One run of `context` says a cheaper or a fallback model was used."
  @spec cheaper?(map()) :: boolean()
  def cheaper?(%{record: %{fell_back_calls: count}}) when is_integer(count), do: count > 0
  def cheaper?(_context), do: false

  @doc """
  Why the run's calls left their job's model, one sentence for each reason its steps kept, at
  most three; how many calls did when no step kept why; none when no call did.
  """
  @spec reasons(map()) :: [String.t()]
  def reasons(%{fell_back_calls: 0}), do: []

  def reasons(%{fell_back_calls: count, step_runs: step_runs}) do
    step_runs
    |> Enum.map(&get_in(&1.output || %{}, ["fell_back"]))
    |> Enum.filter(&is_map/1)
    |> Enum.map(&reason/1)
    |> Enum.uniq()
    |> Enum.take(@shown)
    |> case do
      [] -> [counted(count)]
      lines -> lines
    end
  end

  defp reason(%{"said" => said}) when is_binary(said) and said != "", do: said

  defp reason(%{"why" => "budget", "from" => from}),
    do:
      gettext("The cheaper model was used instead of {$model}: a budget is near its cap.",
        model: from
      )

  defp reason(%{"why" => "provider_cap", "from" => from}),
    do:
      gettext("The fallback model was used instead of {$model}: its provider reached its cap.",
        model: from
      )

  defp reason(%{"why" => "refusal", "from" => from}),
    do: gettext("The fallback model was used: {$model} refused the request.", model: from)

  defp reason(%{"why" => why, "from" => from}) when why in ["model_off", "provider_off"],
    do: gettext("The fallback model was used: {$model} is turned off.", model: from)

  defp reason(%{"from" => from}),
    do: gettext("The fallback model was used: {$model} could not be used.", model: from)

  defp counted(count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{The fallback model answered {$count} call.}}\n* {{The fallback model answered {$count} calls.}}",
        count: count
      )
end
