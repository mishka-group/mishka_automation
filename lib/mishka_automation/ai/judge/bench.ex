# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Judge.Bench do
  @moduledoc """
  The judges of a site, and which of them may grade what a model wrote (#333): the model of the
  `judge` job, else its fallback, never one that wrote the answer. A model that grades its own work
  passes too much.

  `of/1` reads them once for a run of a suite; `pick/2` is pure, so each example is graded apart from
  its own writers: two models are one when they have one id, or are one model under two ids
  (`MishkaAutomation.AI.Judge.canonical/1`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.{Judge, Models, WorstCase}
  alias MishkaAutomation.Model

  @typedoc "The judges in the order they are asked, each as `MishkaAutomation.AI.Models` answers it, and what the site's models are known as."
  @type t :: %{judges: [map()], why: String.t() | nil, known: %{String.t() => term()}}

  @doc "The judges of `site_id`. The job, its models, and one read of the site's models."
  @spec of(String.t()) :: t()
  def of(site_id) do
    case Models.for_job(site_id, Judge.job()) do
      {:ok, judge} ->
        %{judges: [judge | fallback(site_id, judge)], why: nil, known: known(site_id)}

      {:error, why} ->
        %{judges: [], why: Models.unusable(why), known: %{}}
    end
  end

  defp fallback(_site_id, %{fallback: nil}), do: []

  defp fallback(site_id, %{fallback: %{id: id}, effort: effort}) do
    case Models.for_model(site_id, id) do
      {:ok, judge} -> [%{judge | effort: effort}]
      {:error, _why} -> []
    end
  end

  defp known(site_id) do
    Model
    |> Ash.Query.select([:id, :model_id])
    |> Ash.Query.load(provider: [:kind, :wire])
    |> Ash.read!(tenant: site_id, authorize?: false, page: false)
    |> Map.new(&{&1.model_id, Judge.canonical(&1.model_id, &1.provider)})
  end

  @doc "The judge that may grade what the models `writers` (their ids) wrote, or the sentence of why none may."
  @spec pick(t(), [String.t()]) :: {:ok, map()} | {:error, String.t()}
  def pick(%{judges: [], why: why}, _writers),
    do: {:error, gettext("The site has no judge that answers. {$why}", why: why)}

  def pick(%{judges: judges, known: known}, writers) do
    case Enum.find(judges, &apart?(&1.model.model_id, writers, known)) do
      nil -> {:error, gettext("No judge may grade this model: it would grade its own work.")}
      judge -> {:ok, judge}
    end
  end

  defp apart?(id, writers, known),
    do: not Enum.any?(writers, &(&1 == id or same?(known[&1], known[id])))

  @doc "The names of those of `judges` whose price nobody knows."
  @spec unpriced([map()]) :: [String.t()]
  def unpriced(judges) do
    for %{provider: provider, model: model} <- judges,
        not WorstCase.priced?(provider, model),
        do: model.model_id
  end

  defp same?(nil, _other), do: false
  defp same?(one, other), do: one == other
end
