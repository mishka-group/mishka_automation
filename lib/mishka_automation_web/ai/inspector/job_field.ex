# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AI.Inspector.JobField do
  @moduledoc """
  What answers an AI step, as its "Model" is picked (`MishkaAutomation.AI.Builder.PromptSetup`), a
  mishka_gervaz field type that shows and holds nothing: the model, the effort, what follows a
  refusal or a failure, and whether the cheaper model may answer near a budget. The fallback and the
  budget's word are the job's, set in Settings for every step, so they are read here with a link
  there; a step that names a model has no fallback.
  """
  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomationWeb.{FormState, Routes}

  @levels %{"low" => 1, "medium" => 2, "high" => 3, "max" => 4}

  @impl true
  def render(assigns, _config) do
    state = assigns.state
    offers = state.defaults[:offers]
    effort = Map.get(@levels, FormState.value(state, :effort, ""))

    {job, rows} =
      case Offers.of(FormState.value(state, :model, "job:default")) do
        %{"job" => key} -> offers |> Offers.job(key) |> job_rows(effort)
        %{"model_id" => id} -> {nil, model_rows(offers, id, effort)}
        nil -> {nil, []}
      end

    assigns = assign(assigns, job: job, rows: rows)

    ~H"""
    <div data-role="automation-own-label" data-testid="ai-job-facts">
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

  defp job_rows(nil, _effort), do: {nil, []}

  defp job_rows(job, effort) do
    {job,
     [
       {"model", gettext("Model"), job.model_name || gettext("none yet")},
       {"effort", gettext("Effort"), Providers.effort(effort || job.effort)},
       {"fallback", gettext("If it refuses or fails"), fallback(job)},
       {"cheaper", gettext("Near a budget"), cheaper(job)}
     ]}
  end

  defp model_rows(offers, id, effort) do
    name =
      Enum.find_value((offers || %{})[:models] || [], gettext("not on this site now"), fn
        {label, ^id} -> label
        _other -> nil
      end)

    [
      {"model", gettext("Model"), name},
      {"effort", gettext("Effort"), Providers.effort(effort || 2)},
      {"fallback", gettext("If it refuses or fails"), gettext("the step stops")},
      {"cheaper", gettext("Near a budget"), gettext("the same model answers")}
    ]
  end

  defp fallback(%{fallback: "stop"}), do: gettext("the step stops")
  defp fallback(%{fallback: id, labels: labels}), do: Map.get(labels, id, id)

  defp cheaper(%{cheaper?: true, fallback: fallback}) when fallback != "stop",
    do: gettext("may use the cheaper model")

  defp cheaper(_job), do: gettext("the same model answers")

  @impl true
  def parse_params(_value, _config), do: nil

  @impl true
  def default_ui, do: %{type: :text}
end
