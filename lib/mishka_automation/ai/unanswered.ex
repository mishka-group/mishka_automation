# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Unanswered do
  @moduledoc """
  The AI steps of a draft that no model answers on its site, and why in a sentence: the job has no
  model, the model is gone or off or reads no pictures where the step looks at one, or its provider
  has no key or is turned off. A run would stop at
  such a step, so the workflow's to-do list says it before it is published
  (`MishkaAutomation.AI.Hooks.ToDo`).

  A step asks one model, by its job or by name. A comparison asks each of its candidates and the
  judge, and goes on without one of them, so it `stops?` a run only when no candidate answers; the
  editor's Audit warns of the rest (`MishkaAutomationWeb.AI.StepAudit`).
  """
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.AI.{Judge, Models, Picture}
  alias MishkaAutomation.Plugins

  @typedoc "One step no model answers: its id, why, and whether a run stops there."
  @type step :: %{id: String.t(), why: String.t(), stops?: boolean()}

  @doc """
  The steps of `steps` (a draft's, text keys) that no model answers on `site_id`, in order. No
  query when none is an AI step, else those of `MishkaAutomation.AI.Models.unanswered/2`, once for
  all of them.
  """
  @spec steps([map()], String.t()) :: [step()]
  def steps(steps, site_id) do
    {asking, silent} = read(steps, site_id)

    for {id, asks} <- asking,
        why = Enum.find_value(asks, &silent[&1]),
        do: %{id: id, why: why, stops?: stops?(asks, silent)}
  end

  @doc """
  What the steps of `steps` that a run would stop at ask in vain, each once: `named`, the job or the
  model as `MishkaAutomation.AI.Builder.Offers.named/1` writes it, `why`, and `picture?`, whether it is
  to look at a picture. The queries of `steps/2`.
  """
  @spec asks([map()], String.t()) :: [%{named: String.t(), why: String.t(), picture?: boolean()}]
  def asks(steps, site_id) do
    {asking, silent} = read(steps, site_id)

    for {_id, asks} <- asking,
        stops?(asks, silent),
        ask <- asks -- [judge()],
        uniq: true,
        do: %{named: Offers.named(ask), why: silent[ask], picture?: ask["picture"] == true}
  end

  # Each AI step with what it asks, and the sentence of every ask no model answers.
  defp read(steps, site_id) do
    asking = for step <- steps, ai?(step), do: {step["id"], asked(step["settings"] || %{})}

    silent =
      site_id
      |> Models.unanswered(for({_id, asks} <- asking, ask <- asks, uniq: true, do: ask))
      |> Map.new(fn {ask, why, model} -> {ask, sentence(why, ask, model)} end)

    {asking, silent}
  end

  defp stops?(asks, silent), do: Enum.all?(asks -- [judge()], &silent[&1])

  @doc "What the Audit says of such a step beside its `why`, in the reader's language."
  @spec words() :: %{message: String.t(), suggestion: String.t()}
  def words,
    do: %{
      message: gettext("No model answers it"),
      suggestion:
        gettext(
          "Give the provider a key, or the job a model, in Settings, Models and providers, or pick another model on the step."
        )
    }

  @doc "Whether `step` (text keys) is of a type that asks a model."
  @spec ai?(map()) :: boolean()
  def ai?(%{"type" => type}) do
    case Plugins.fetch(:step_types, type) do
      {:ok, module} -> Plugins.values(module).kind == :ai
      :error -> false
    end
  end

  def ai?(_step), do: false

  defp asked(%{"candidates" => [_one | _more] = candidates}),
    do: Enum.map(candidates, &named/1) ++ [judge()]

  defp asked(settings) do
    case Picture.looks?(settings) do
      true -> [settings |> named() |> Map.put("picture", true)]
      false -> [named(settings)]
    end
  end

  defp named(settings) do
    case {settings |> Offers.named() |> Offers.of(), settings["fallback_id"]} do
      {%{"model_id" => _id} = ask, id} when is_binary(id) -> Map.put(ask, "fallback_id", id)
      {ask, _none} -> ask
    end
  end

  defp judge, do: %{"job" => Judge.job()}

  defp sentence(:no_job, %{"job" => key}, _model) do
    case Plugins.fetch(:model_jobs, key) do
      {:ok, module} ->
        said(gettext_noop("The job \"{$job}\" has no model on this site."),
          job: module.info().label
        )

      :error ->
        said(gettext_noop("This site has no job \"{$job}\" now."), job: key)
    end
  end

  defp sentence(:no_model, _ask, _model),
    do: said(gettext_noop("The model it names is not on this site any more."), [])

  defp sentence(:model_off, _ask, model),
    do: said(gettext_noop("The model {$model} is off."), model: model.model_id)

  defp sentence(:no_pictures, _ask, model),
    do:
      said(gettext_noop("The model {$model} reads no pictures, and this step looks at one."),
        model: model.model_id
      )

  defp sentence(:provider_off, _ask, %{provider: provider}),
    do: said(gettext_noop("{$provider} is turned off."), provider: provider.name)

  defp sentence(_not_connected_or_no_key, _ask, %{provider: provider}),
    do: said(gettext_noop("{$provider} has no key."), provider: provider.name)

  defp said(text, values), do: plain("default", text, values)
end
