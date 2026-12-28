# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.FieldTypes.JobRows do
  @moduledoc """
  The jobs of `MishkaAutomation.Settings.JobsForm`, drawn as the design's table "Which model does
  which job": a head row (Job, Model, Effort, If it refuses or fails, Calls today), then one row
  per job with its tile, its name and what it is for, a select of the models, four bars for the
  effort (low, medium, high, max), a select of the fallbacks (another model, or stop as
  "unknown") and its calls today, the usage rows' (`calls` in the form's `defaults`,
  `%{job_id => count}`; nil draws a dash, for a person who may not read usage). With no model a
  job may take, a hint under the table says why and links to Test it on a connected provider's
  page (`test_it`, nil when none is connected).

  The rows come from the form's `defaults` (`rows`, `MishkaAutomation.Settings.Providers.jobs/2`),
  the models a job may take from `models` (`{label, id}`, `MishkaAutomation.Settings.Providers.job_models/1`),
  and the value is `%{job_id => %{"model", "effort", "fallback"}}`, each model a model row's id. A
  job with no model yet offers "Pick a model" first, one that has a model "No model", and says under
  its row that its steps stop once it is saved so; a job whose model or fallback may no longer
  take a job (turned off, or not tested) still shows it as chosen, marked "(off)" or "(not
  tested)", so the row says what it uses and a save of another job posts it unchanged. One that did not
  pass Safety says under its row why, that no workflow with a step on this job is published, and the way
  there: Safety, to try it again, or another pick. The effort
  bars are radios, so a press is a change of the form like any other; a row that differs from
  what is saved has the amber edge. A job with no model holds neither an effort nor a fallback
  (`MishkaAutomation.ModelJob` is one row with its model, and a step of a job without one stops), so both
  are off until a model is picked, and the row says so; both are still posted, hidden, so a job put
  back as it was is no change. A refused job (`key_errors?/0`) has the rose edge and
  `data-refused`, and its sentence is said above the table with the job's name. The stock label
  above the field is not drawn (`MishkaAutomationWeb.UIAdapter.field_wrapper/1`).

  With more than 20 models to pick from, the model and the fallback are each a list to search
  instead of a select (`MishkaAutomationWeb.Settings.ModelPick`).
  """

  @behaviour MishkaGervaz.Form.Behaviours.FieldType

  use Phoenix.Component
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.Safety
  alias MishkaAutomation.Settings.Providers
  alias MishkaAutomationWeb.{Components, Routes}
  alias MishkaAutomationWeb.Settings.{Frame, ModelPick}
  alias MishkaCmsCore.Localized

  # Five columns while the field is 780px wide or more, the two selects 190px at least so a model's
  # name is not cut; below that a job is a card of two columns: its name across, then the two
  # selects, the effort and the calls, each with its label, and on a phone one under the other.
  @grid "grid-cols-[minmax(150px,1.2fr)_minmax(190px,1.4fr)_108px_minmax(190px,1.4fr)_64px] @max-[779px]:grid-cols-2 @max-[479px]:grid-cols-1"

  @impl true
  def render(assigns, _config) do
    saved = assigns.state.defaults[:rows] || []
    held = if is_map(assigns.value), do: assigns.value, else: %{}
    models = assigns.state.defaults[:models] || []
    key_errors = assigns[:key_errors] || %{}

    rows =
      for job <- saved do
        given = Map.get(held, job.id, %{})
        model = model(given, job)
        fallback = given["fallback"] || job.fallback
        effort = effort(given["effort"], job.effort)

        %{
          job: job,
          model: model,
          fallback: fallback,
          effort: effort,
          changed?: {model, fallback, effort} != {job.model, job.fallback, job.effort},
          held?: is_binary(model),
          errors: Map.get(key_errors, job.id, []),
          cleared?: is_nil(model) and is_binary(job.model),
          unsafe: unsafe(job, first: model, second: fallback),
          models: with_own(models, job, job.model),
          fallbacks: with_own(models, job, job.fallback)
        }
      end

    assigns =
      assign(assigns,
        rows: rows,
        models: models,
        grid: @grid,
        form_id: assigns.static.id,
        calls: assigns.state.defaults[:calls],
        test_it: assigns.state.defaults[:test_it],
        strict?: assigns.state.defaults[:second] == "stop"
      )

    ~H"""
    <div class="@container" data-role="automation-job-rows">
      <%= for row <- @rows, message <- row.errors do %>
        <div
          role="alert"
          class="mb-2.5 rounded-[11px] border border-[#f0d5dc] bg-[#fbeef1] px-3 py-[9px] text-[12.5px] font-bold text-[#a23a52]"
          data-testid="settings-jobs-refused"
        >
          {gettext("{$job}: {$sentence}", job: row.job.name, sentence: message)}
        </div>
      <% end %>
      <div class={[
        "grid gap-3 px-3 pb-[7px] text-[10.5px] font-bold text-[#6f6d68] @max-[779px]:hidden",
        @grid
      ]}>
        <span>{gettext("Job")}</span>
        <span>{gettext("Model")}</span>
        <span>{gettext("Effort")}</span>
        <span>{gettext("If it refuses or fails")}</span>
        <span class="text-right">{gettext("Calls today")}</span>
      </div>
      <div class="flex flex-col gap-1.5">
        <div
          :for={row <- @rows}
          class={[
            "grid items-center gap-3 rounded-xl border bg-[#faf9f6] px-3 py-[9px]",
            @grid,
            (row.errors != [] && "border-[#d98a9a]") ||
              (row.changed? && "border-[#f0e1b8]") || "border-[#ecebe6]"
          ]}
          data-refused={row.errors != []}
          data-testid={"settings-job-" <> row.job.id}
        >
          <%!-- What is off posts nothing, and a job put back as it was would then differ from what
                is saved. --%>
          <input
            :for={{key, value} <- [effort: row.effort, fallback: row.fallback]}
            :if={!row.held?}
            type="hidden"
            name={"#{@name}[#{row.job.id}][#{key}]"}
            value={value}
            disabled={@disabled}
          />
          <div class="flex min-w-0 items-center gap-[9px] @max-[779px]:col-span-full">
            <Frame.tile tone={row.job.tone} icon={row.job.icon} size={28} radius="rounded-lg" />
            <span class="min-w-0">
              <span class="block text-[12.5px] font-bold text-[#17161a]">{row.job.name}</span>
              <span class="block text-[11px] font-medium text-[#6f6d68]">{row.job.sub}</span>
            </span>
          </div>
          <div class="min-w-0">
            <.label>{gettext("Model")}</.label>
            <.pick
              id={"#{@form_id}-#{row.job.id}-model"}
              name={"#{@name}[#{row.job.id}][model]"}
              label={gettext("Model of the job {$job}", job: row.job.name)}
              value={row.model || ""}
              fixed={[{none(row.job), ""}]}
              models={row.models}
              disabled={@disabled}
              class="font-semibold text-[#17161a]"
              testid={"settings-job-#{row.job.id}-model"}
            />
          </div>
          <span class="flex flex-wrap items-center gap-1.5">
            <.label>{gettext("Effort")}</.label>
            <span
              class={["flex gap-0.5", !row.held? && "opacity-50"]}
              role="radiogroup"
              aria-label={gettext("Effort")}
              aria-disabled={to_string(!row.held?)}
            >
              <label
                :for={level <- 1..4}
                title={
                  (row.held? && gettext("Effort {$word}", word: Providers.effort(level))) ||
                    model_first()
                }
                class={[
                  "relative block h-4 w-[9px] rounded-[2px]",
                  (row.held? && "cursor-pointer") || "cursor-not-allowed",
                  (level <= row.effort && "bg-[#5b57d6]") || "bg-[#e4e2dc]"
                ]}
              >
                <input
                  type="radio"
                  name={"#{@name}[#{row.job.id}][effort]"}
                  value={level}
                  checked={level == row.effort}
                  disabled={@disabled or !row.held?}
                  aria-label={gettext("Effort {$word}", word: Providers.effort(level))}
                  class="absolute inset-0 m-0 cursor-[inherit] appearance-none opacity-0"
                  data-testid={"settings-job-" <> row.job.id <> "-effort-#{level}"}
                />
              </label>
            </span>
            <span class="text-[11px] font-semibold text-[#5c5a54]">{Providers.effort(row.effort)}</span>
          </span>
          <div class="min-w-0">
            <.label>{gettext("If it refuses or fails")}</.label>
            <.pick
              id={"#{@form_id}-#{row.job.id}-fallback"}
              name={"#{@name}[#{row.job.id}][fallback]"}
              label={gettext("Fallback of the job {$job}", job: row.job.name)}
              value={row.fallback}
              fixed={[{gettext(~s(stop as "unknown")), "stop"}]}
              fixed_last?
              models={row.fallbacks}
              disabled={@disabled or !row.held?}
              class="text-[#3a382f] disabled:cursor-not-allowed disabled:opacity-50"
              testid={"settings-job-#{row.job.id}-fallback"}
            />
          </div>
          <span
            class={[
              "text-right text-[13.5px] @max-[779px]:text-left font-semibold tracking-[-0.02em] text-[#17161a]",
              Components.space_font()
            ]}
            data-testid={"settings-job-" <> row.job.id <> "-calls"}
          >
            <.label>{gettext("Calls today")}</.label>
            {(@calls && Localized.number(Map.get(@calls, row.job.id, 0))) || "—"}
          </span>
          <p
            :if={row.model not in [nil, "", row.job.model]}
            class="col-span-full m-0 text-[11.5px] font-medium text-[#6f6d68]"
          >
            {gettext("Not sure about this model?")}
            <.link
              href={Routes.evals_path(%{"job" => row.job.id, "try" => row.model})}
              target="_blank"
              class="font-bold text-[#4f4bcc] no-underline"
              data-testid={"settings-job-" <> row.job.id <> "-try"}
            >
              {gettext("Try it first")}
            </.link>
          </p>
          <div
            :for={{place, why} <- row.unsafe}
            class={[
              "col-span-full text-[11.5px] font-semibold [overflow-wrap:anywhere]",
              (place == :second && "text-[#8a5a00]") || "text-[#a5294a]"
            ]}
            data-testid={"settings-job-" <> row.job.id <> "-unsafe"}
            data-place={place}
          >
            <span :if={place == :second} class="font-bold">
              {gettext("Left out: did not pass Safety.")}
            </span>
            {why} {what_follows(place, @strict?)}
            <.link
              href={Routes.eval_suite_path("safety", "models")}
              target="_blank"
              class="font-bold text-[#4f4bcc] no-underline"
              data-testid={"settings-job-" <> row.job.id <> "-safety"}
            >
              {(place == :second && gettext("Try Safety again")) || gettext("Open Safety")}
            </.link>
          </div>
          <p
            :if={row.cleared?}
            class="col-span-full m-0 text-[11.5px] font-semibold text-[#8a5a00]"
            data-testid={"settings-job-" <> row.job.id <> "-cleared"}
          >
            {gettext("Once saved, steps with this job stop until it has a model again.")}
          </p>
          <p
            :if={!row.held? and !row.cleared? and @models != []}
            class="col-span-full m-0 text-[11.5px] font-medium text-[#6f6d68]"
            data-testid={"settings-job-" <> row.job.id <> "-model-first"}
          >
            {model_first()}
          </p>
        </div>
      </div>
      <p
        :if={@models == []}
        class="m-0 mt-2.5 rounded-xl border border-dashed border-[#e2e0da] px-3 py-2.5 text-xs font-medium text-[#6f6d68]"
        data-testid="settings-jobs-no-model"
      >
        <span :if={@test_it}>
          {gettext("No model has passed its conformance test yet, so a job has no model to pick.")}
          <.link
            navigate={@test_it}
            class="font-bold text-[#4f4bcc] no-underline"
            data-testid="settings-jobs-test-it"
          >
            {gettext("Test it")}
          </.link>
        </span>
        <span :if={!@test_it}>
          {gettext(
            "No provider is connected yet, so a job has no model to pick. Add a provider first."
          )}
        </span>
      </p>
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :string, required: true)
  attr(:fixed, :list, required: true, doc: "the choices that are no model, `{label, value}`")
  attr(:fixed_last?, :boolean, default: false, doc: "a select lists them after the models")
  attr(:models, :list, required: true)
  attr(:disabled, :boolean, required: true)
  attr(:class, :string, required: true)
  attr(:testid, :string, required: true)

  # A select while the models fit in one, a list to search once they do not.
  defp pick(assigns) do
    assigns = assign(assigns, :long?, length(assigns.models) > ModelPick.page())

    ~H"""
    <.live_component
      :if={@long?}
      module={ModelPick}
      id={@id}
      name={@name}
      label={@label}
      value={@value}
      fixed={@fixed}
      models={@models}
      disabled={@disabled}
      testid={@testid}
    />
    <select
      :if={!@long?}
      name={@name}
      aria-label={@label}
      disabled={@disabled}
      class={[
        "h-8 w-full min-w-0 rounded-[9px] border border-[#ecebe6] bg-white px-1.5 text-[11px] outline-none",
        @class,
        Components.mono_font()
      ]}
      data-testid={@testid}
    >
      <option
        :for={{label, id} <- (@fixed_last? && @models ++ @fixed) || @fixed ++ @models}
        value={id}
        selected={id == @value}
      >
        {label}
      </option>
    </select>
    """
  end

  # Which of the job's two models did not pass Safety, and why.
  defp unsafe(job, places) do
    for {place, id} <- places, why = Map.get(job[:unsafe] || %{}, id), do: {place, why}
  end

  defp what_follows(:first, _strict?), do: Safety.stops()

  defp what_follows(:second, true),
    do:
      gettext(
        "No workflow whose step asks this job is published until you pick another one here."
      )

  defp what_follows(:second, false),
    do: gettext("The job has no second model until it passes, or you pick another one here.")

  defp model_first,
    do: gettext("Pick a model first. Its effort and what it falls back to are kept with it.")

  defp none(%{model: nil}), do: gettext("Pick a model")
  defp none(_job), do: gettext("No model")

  # A cell's head, shown where the head row is not.
  slot(:inner_block, required: true)

  defp label(assigns) do
    ~H"""
    <span class="mb-1 hidden w-full text-[10.5px] font-bold text-[#6f6d68] @max-[779px]:block">
      {render_slot(@inner_block)}
    </span>
    """
  end

  # An empty model posted for a job clears it; a job not posted keeps its saved one.
  defp model(%{"model" => ""}, _job), do: nil
  defp model(%{"model" => id}, _job) when is_binary(id), do: id
  defp model(_given, job), do: job.model

  # The models a job may take, with the saved one (`id`, its model or its fallback) first when it
  # may no longer take a job, marked as such, so the select still shows it and posts it unchanged.
  defp with_own(models, _job, id) when id in [nil, "stop"], do: models

  defp with_own(models, job, id) do
    case Enum.any?(models, fn {_label, model} -> model == id end) do
      true -> models
      false -> [{Map.get(job.labels, id, id), id} | models]
    end
  end

  defp effort(value, default) do
    case Integer.parse(to_string(value || "")) do
      {number, ""} when number in 1..4 -> number
      _other -> default
    end
  end

  @doc ~s(The jobs as posted: `%{job_id => %{"model", "effort", "fallback"}}`.)
  @impl true
  def parse_params(%{} = value, _config) when not is_struct(value) do
    for {id, %{} = row} <- value, into: %{} do
      {id, Map.take(row, ["model", "effort", "fallback"])}
    end
  end

  def parse_params(_value, _config), do: %{}

  @impl true
  def key_errors?, do: true
end
