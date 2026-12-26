# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.JobField do
  @moduledoc """
  What answers an AI step, under its "Model" (`MishkaAutomation.AI.Builder.PromptSetup`), a
  mishka_gervaz field type that shows and holds nothing: what the step cost a run lately, when it
  has called a model, "If it fails" with the fallback, then the model, the effort and whether the
  cheaper model may answer near a budget. The fallback and the
  budget's word are the job's, set in Settings for every step, so they are read here with a link
  there; a step that names a model has the one picked under it, else none. A second model that did not pass Safety answers
  nothing (`MishkaAutomation.Evals.Safety`), so it is no fallback here: the step stops, with why and the way
  to Safety. A model no price is known for says what cannot count it.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.AI.Builder.{Offers, PromptSetup}
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomationWeb.{FormState, Routes}
  alias MishkaAutomationWeb.Run.Costs

  @levels %{"low" => 1, "medium" => 2, "high" => 3, "max" => 4}

  @impl true
  def render(assigns, _config) do
    state = assigns.state
    offers = state.defaults[:offers]
    effort = Map.get(@levels, FormState.value(state, :effort, ""))

    {job, fails, rows} =
      case Offers.of(FormState.value(state, :model, "job:default")) do
        %{"job" => key} -> offers |> Offers.job(key) |> job_rows(effort)
        %{"model_id" => id} -> {nil, own_fallback(state, offers), model_rows(offers, id, effort)}
        nil -> {nil, nil, []}
      end

    unpriced? = Offers.unpriced?(offers, Offers.of(FormState.value(state, :model, "job:default")))

    assigns =
      assign(assigns,
        job: job,
        fails: fails,
        rows: rows,
        cost: cost(offers),
        unpriced?: unpriced?,
        agent?: PromptSetup.holds?(state, :max_cost)
      )

    ~H"""
    <div data-role="automation-own-label" data-testid="ai-job-facts">
      <p
        :if={@cost}
        class="m-0 -mt-1.5 mb-2.5 text-right text-[11.5px] font-medium text-(--pb-text-hint)"
        title={gettext("The average of its last runs that called a model.")}
        data-testid="ai-job-cost"
      >
        {gettext("about {$cost} a run", cost: @cost)}
      </p>
      <div :if={@fails} class="mb-2.5">
        <div class="mb-1.5 text-[10.5px] font-bold text-(--pb-text-hint)">
          {gettext("If it fails")}
        </div>
        <div class="flex min-h-[42px] items-center justify-between gap-2 rounded-[11px] border border-(--pb-border) bg-(--pb-float) px-3 text-[12.5px] font-semibold text-(--pb-text-2)">
          <span class="min-w-0 break-words" data-testid="ai-job-fallback">{@fails}</span>
          <span
            :if={@job && falls_back?(@job)}
            class="flex-none text-[11.5px] font-medium text-(--pb-text-hint)"
          >
            {gettext("fallback")}
          </span>
        </div>
        <p
          :if={@job && left_out(@job)}
          class="m-0 mt-1.5 text-[11.5px] font-semibold text-[#8a5a00] [overflow-wrap:anywhere]"
          data-testid="ai-job-left-out"
        >
          {gettext("Its second model is left out.")} {left_out(@job)}
          <.link
            navigate={Routes.eval_suite_path("safety", "models")}
            class="font-extrabold text-(--pb-focus) no-underline"
            data-testid="ai-job-safety"
          >
            {gettext("Open Safety")}
          </.link>
        </p>
      </div>
      <dl
        :if={@rows != []}
        class="m-0 flex flex-col gap-[7px] rounded-[12px] border border-(--pb-border) bg-(--pb-float) px-3 py-2.5 text-[12px] font-medium"
      >
        <div :for={{key, label, value} <- @rows} class="flex justify-between gap-2">
          <dt class="shrink-0 text-(--pb-text-hint)">{label}</dt>
          <dd
            class="m-0 min-w-0 break-words text-right font-bold text-(--pb-text-2)"
            data-testid={"ai-job-" <> key}
          >
            {value}
          </dd>
        </div>
      </dl>
      <p
        :if={@job && is_nil(@job.model)}
        role="alert"
        class="m-0 mt-1.5 text-[11.5px] font-bold text-(--pb-danger)"
        data-testid="ai-job-no-model"
      >
        {gettext("The job {$job} has no model on this site, so the step fails until it has one.",
          job: @job.name
        )}
      </p>
      <p
        :if={@unpriced?}
        role="status"
        class="m-0 mt-1.5 text-[11.5px] font-semibold text-[#8a5a00]"
        data-testid="ai-job-no-price"
      >
        {(@agent? &&
            gettext(
              "No price is known for this model, so Most cost and the budgets cannot count it. Most rounds and Most tool calls still stop the step."
            )) || gettext("No price is known for this model, so the budgets cannot count it.")}
      </p>
      <.link
        navigate={Routes.settings_path("models")}
        class="mt-1.5 inline-flex text-[11px] font-extrabold text-(--pb-focus) no-underline"
        data-testid="ai-job-settings"
      >
        {gettext("Which model does which job")}
      </.link>
    </div>
    """
  end

  defp cost(%{usual: %{"spent" => spent} = usual}) do
    case Decimal.gt?(spent, 0) do
      true -> Costs.a_run(usual)
      false -> nil
    end
  end

  defp cost(_offers), do: nil

  defp job_rows(nil, _effort), do: {nil, nil, []}

  defp job_rows(job, effort) do
    {job, fallback(job),
     [
       {"model", gettext("Model"), job.model_name || gettext("none yet")},
       {"effort", gettext("Effort"), Providers.effort(effort || job.effort)},
       {"cheaper", gettext("Near a budget"), cheaper(job)}
     ]}
  end

  defp own_fallback(state, offers) do
    case FormState.value(state, :fallback_id, nil) do
      none when none in [nil, ""] -> gettext("the step stops")
      id -> model_name(offers, id)
    end
  end

  defp model_name(offers, id) do
    (offers || %{})[:labels][id] ||
      Enum.find_value((offers || %{})[:models] || [], gettext("not on this site now"), fn
        {label, ^id} -> label
        _other -> nil
      end)
  end

  defp model_rows(offers, id, effort) do
    name = model_name(offers, id)

    [
      {"model", gettext("Model"), name},
      {"effort", gettext("Effort"), Providers.effort(effort || 2)},
      {"cheaper", gettext("Near a budget"), gettext("the same model answers")}
    ]
  end

  defp fallback(%{fallback: id, labels: labels} = job),
    do: if(falls_back?(job), do: Map.get(labels, id, id), else: gettext("the step stops"))

  # Near a budget the job's second model answers, when it has one that may.
  defp cheaper(job) do
    case job.cheaper? and falls_back?(job) do
      true -> gettext("may use the cheaper model")
      false -> gettext("the same model answers")
    end
  end

  defp falls_back?(job), do: job.fallback != "stop" and is_nil(left_out(job))

  # Why the job's second model answers nothing, nil when it may.
  defp left_out(%{fallback: id, unsafe: unsafe}), do: unsafe[id]

  @impl true
  def parse_params(_value, _config), do: nil

  @impl true
  def default_ui, do: %{type: :text}
end
