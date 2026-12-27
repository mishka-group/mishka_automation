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
  site."), and the set-up lets a person pick another job of the site, one that has a model, and for a
  step that looks at a picture one whose model reads them (`c:MishkaAutomation.Template.Need.missing/2`).
  The job Default is picked already when it can do the work, else the first that can.
  """

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.{Ask, Models, Unanswered}
  alias MishkaAutomation.AI.Builder.Offers
  alias MishkaAutomation.Template.Need
  alias MishkaAutomationWeb.Routes

  @doc "The need, as an entry holds it."
  @spec need() :: map()
  def need,
    do: %{
      kind: :setup,
      check: __MODULE__,
      name: gettext("A model key"),
      in_sentence: gettext("a model key"),
      help: gettext("An admin sets one under Settings, Models.")
    }

  @impl true
  def connected?(site_id), do: Ask.available?(site_id, "fast_cheap")

  @impl true
  def missing(site_id, steps) do
    case Unanswered.asks(steps, site_id) do
      [] -> nil
      silent -> offered(merged(silent), site_id)
    end
  end

  # One question a job: asked with a picture and without, the job that takes its place must do both.
  defp merged(silent) do
    silent
    |> Enum.group_by(& &1.named)
    |> Enum.map(fn {named, asks} ->
      %{named: named, why: why(asks), picture?: Enum.any?(asks, & &1.picture?)}
    end)
  end

  defp offered(silent, site_id) do
    offers = Offers.read(site_id)

    asked =
      for %{picture?: picture?} = ask <- silent do
        ask |> Map.put(:jobs, answering(offers, picture?, site_id)) |> blind(offers, site_id)
      end

    case Enum.any?(asked, &(&1.jobs != [])) do
      true -> %{why: why(asked), instead: Enum.map(asked, &instead_key/1)}
      false -> %{why: why(asked), instead: []}
    end
  end

  # Says so when only the picture keeps the jobs of the site that have a model from this one.
  defp blind(%{picture?: true, jobs: [], why: why} = ask, offers, site_id) do
    case answering(offers, false, site_id) do
      [] -> ask
      _blind -> %{ask | why: gettext("{$why} No other job here reads pictures.", why: why)}
    end
  end

  defp blind(ask, _offers, _site_id), do: ask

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

  defp instead_key(%{named: named, why: why, jobs: jobs}) do
    options = jobs ++ [{gettext("Leave it, a model comes later"), Need.later()}]

    [
      name: key(named),
      type: :select,
      label: gettext("{$why} Which job does its work?", why: why),
      options: options,
      default: options |> hd() |> elem(1)
    ]
  end

  # The jobs of the site a model answers, each with it, the job Default first. For a picture only
  # those whose own model reads one.
  defp answering(%{jobs: jobs} = offers, picture?, site_id) do
    asks = for job <- jobs, do: %{"job" => job.id, "picture" => picture?}
    silent = for {%{"job" => id}, _why, _model} <- Models.unanswered(site_id, asks), do: id

    %{offers | jobs: Enum.reject(jobs, &(&1.id in silent)), models: []}
    |> Offers.choices([], picture?)
    |> Enum.sort_by(fn {_label, value} -> value != Offers.named(%{}) end)
  end

  defp asking(settings, picked) do
    case Offers.of(picked[settings |> Offers.named() |> key()]) do
      nil -> settings
      asked -> settings |> Map.drop(["job", "model_id"]) |> Map.merge(asked)
    end
  end

  defp key(named), do: String.replace(named, ":", "_")
end
