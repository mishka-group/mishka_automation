# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.ModelKey do
  @moduledoc """
  The need of every step that asks a model (`c:MishkaAutomation.StepType.need/0`): the site has a
  model, with a key, for each job the template's own steps ask, or the model a step names, which an
  admin sets under Settings, Models. It asks what the to-do list of the workflow made from it asks
  (`MishkaAutomation.AI.Unanswered`), so the two never differ: a comparison that one of its
  candidates can answer misses nothing. A template that lists the need with no step to ask for has it
  with a model for `fast_cheap` or `default`.

  What is missing is said as that list says it ("The job \"Fast and cheap\" has no model on this
  site."), and the set-up lets a person pick another job of the site, one that has a model
  (`c:MishkaAutomation.Template.Need.missing/2`).
  """

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.{Ask, Models, Unanswered}
  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomationWeb.Routes

  @doc "The need, as an entry holds it."
  @spec need() :: map()
  def need,
    do: %{
      kind: :setup,
      check: __MODULE__,
      name: gettext("A model key"),
      help: gettext("An admin sets one under Settings, Models.")
    }

  @impl true
  def connected?(site_id), do: Ask.available?(site_id, "fast_cheap")

  @impl true
  def missing(site_id, steps) do
    case Unanswered.asks(steps, site_id) do
      [] -> nil
      silent -> %{why: why(silent), instead: instead_keys(silent, answering(site_id))}
    end
  end

  @impl true
  def instead(%{"settings" => %{"candidates" => [_one | _more] = candidates}} = step, picked) do
    put_in(step, ["settings", "candidates"], Enum.map(candidates, &asking(&1, picked)))
  end

  def instead(step, picked) do
    case Unanswered.ai?(step) do
      true -> Map.put(step, "settings", asking(step["settings"] || %{}, picked))
      false -> step
    end
  end

  @impl true
  def path, do: Routes.settings_path("models")

  defp why(silent), do: silent |> Enum.map(& &1.why) |> Enum.uniq() |> Enum.join(" ")

  defp instead_keys(_silent, []), do: []

  defp instead_keys(silent, answering) do
    for %{named: named, why: why} <- silent do
      [
        name: key(named),
        type: :select,
        label: gettext("{$why} Which job does its work?", why: why),
        options: [{gettext("Leave it, a model comes later"), ""} | answering]
      ]
    end
  end

  # The jobs of the site a model answers, each with it.
  defp answering(site_id) do
    %{jobs: jobs} = offers = Offers.read(site_id)
    asks = for job <- jobs, do: %{"job" => job.id}
    silent = for {%{"job" => id}, _why, _model} <- Models.unanswered(site_id, asks), do: id

    Offers.choices(%{offers | jobs: Enum.reject(jobs, &(&1.id in silent)), models: []}, [])
  end

  defp asking(settings, picked) do
    case Offers.of(picked[settings |> Offers.named() |> key()]) do
      nil -> settings
      asked -> settings |> Map.drop(["job", "model_id"]) |> Map.merge(asked)
    end
  end

  defp key(named), do: String.replace(named, ":", "_")
end
