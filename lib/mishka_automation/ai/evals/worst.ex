# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Worst do
  @moduledoc """
  The most one trial of a workflow may cost (#330): the sum of `MishkaAutomation.AI.WorstCase` over its
  steps with a model, each asked once (an agent once a round), at the price of the model its job names
  on the site.

  A prompt is filled from the example. What is not known yet is guessed large: an answer of a step
  with a model before it as its `max_tokens`, a page the example does not keep yet as a long one
  (100 KB, some 25,000 tokens), both held to what the model takes. The most a step may read (5 MB
  unless the site says otherwise) would price a first run at many times what it costs; a page longer
  than the guess is measured by what its try cost, before the next examples are asked. A step the example answers costs nothing. An
  answer asked again, for its shape or by a retry, comes on top; the budget gate still holds each call
  before it is sent.

    * `steps/2` reads the models once for a run: at most four queries a job.
    * `of/3` is pure.
  """

  alias MishkaAutomation.AI.{Judge, Models, WorstCase}
  alias MishkaAutomation.{Plugins, Shapes}
  alias MishkaAutomation.Settings.Defaults
  alias MishkaAutomation.Workflow.Definition

  @efforts %{"low" => :low, "medium" => :medium, "high" => :high, "max" => :max}
  @byte 4
  @page 100_000

  @typedoc "The steps with a model of a workflow, each with what answers it: more than one for a step that compares models."
  @type steps :: [%{id: String.t(), module: module(), settings: struct(), answers: [map()]}]

  @doc """
  The steps of `definition` with a model and the model of each on `site_id`; the sentence of the first
  one no model answers.
  """
  @spec steps(Definition.t(), String.t()) :: {:ok, steps()} | {:error, String.t()}
  def steps(definition, site_id) do
    asking =
      for step <- definition.steps,
          {:ok, module} <- [Plugins.fetch(:step_types, step.type)],
          Plugins.values(module).kind in [:ai, :agent],
          do: %{id: step.id, module: module, settings: step.settings}

    answers =
      asking |> Enum.flat_map(&asks/1) |> Enum.uniq() |> Map.new(&{&1, answer(site_id, &1)})

    Enum.reduce_while(asking, {:ok, []}, fn step, {:ok, steps} ->
      found = step |> asks() |> Enum.map(&answers[&1])

      case Enum.find(found, &match?({:error, _why}, &1)) do
        nil -> {:cont, {:ok, steps ++ [Map.put(step, :answers, Enum.map(found, &elem(&1, 1)))]}}
        {:error, why} -> {:halt, {:error, Models.unusable(why)}}
      end
    end)
  end

  # A step that compares models asks each of them, and then the judge of the site.
  defp asks(%{settings: %{candidates: candidates}}),
    do: Enum.map(candidates, &{&1.model_id, &1.job, nil}) ++ [{nil, Judge.job(), nil}]

  defp asks(%{settings: %{model_id: id, job: job} = settings}),
    do: [{id, job, Map.get(settings, :fallback_id)}]

  # A coding agent answers on the machine it works on, with a model that is not the site's.
  defp asks(_no_model), do: []

  defp answer(site_id, {id, _job, fallback}) when is_binary(id),
    do: Models.for_model(site_id, id, fallback: fallback)

  defp answer(site_id, {nil, job, _none}), do: Models.for_job(site_id, job)

  @doc "The names of the models `steps` ask, each once."
  @spec models(steps()) :: [String.t()]
  def models(steps),
    do: steps |> Enum.flat_map(& &1.answers) |> Enum.map(& &1.model.model_id) |> Enum.uniq()

  @doc "The rows of the models `steps` ask, each once."
  @spec model_ids(steps()) :: [String.t()]
  def model_ids(steps),
    do: steps |> Enum.flat_map(& &1.answers) |> Enum.map(& &1.model.id) |> Enum.uniq()

  @doc "The names of the models `steps` ask whose price nobody knows, each once: `of/3` counts them as nothing."
  @spec unpriced(steps()) :: [String.t()]
  def unpriced(steps) do
    for(
      %{answers: answers} <- steps,
      %{provider: provider, model: model} <- answers,
      not WorstCase.priced?(provider, model),
      do: model.model_id
    )
    |> Enum.uniq()
  end

  @doc """
  The most one trial costs from `data`, what its steps read (`"input"`, and `"steps"` with the answers
  the example gives), with `unread` outside pages it does not keep yet.
  """
  @spec of(steps(), map(), keyword()) :: Decimal.t()
  def of(steps, data, opts) do
    given = data["steps"] || %{}

    unread =
      if opts[:unread] in [nil, 0],
        do: 0,
        else: opts[:unread] * min(@page, Defaults.answer_bytes(opts[:site_id]))

    steps
    |> Enum.reject(&is_map_key(given, &1.id))
    |> Enum.reduce({Decimal.new(0), unread}, fn step, {sum, more} ->
      {step.answers
       |> Enum.map(&once(step, &1, data, more, opts[:site_id]))
       |> Enum.reduce(sum, &Decimal.add/2),
       more + (Map.get(step.settings, :max_tokens) || 0) * @byte}
    end)
    |> elem(0)
  end

  defp once(%{module: module, settings: settings}, answer, data, more, site_id) do
    would =
      settings
      |> module.preview(%{site_id: site_id, data: data, sandbox: true})
      |> Shapes.to_data()

    %{
      request: %{
        system: would["system"],
        messages: [%{content: would["prompt"]}],
        max_tokens: settings.max_tokens,
        context: [],
        tools: []
      },
      provider: answer.provider,
      model: answer.model,
      effort: Map.get(@efforts, settings.effort) || answer.effort
    }
    |> WorstCase.of(more)
    |> Decimal.mult(rounds(settings))
  end

  defp rounds(%{rounds: rounds}) when is_integer(rounds), do: rounds
  defp rounds(_settings), do: 1
end
