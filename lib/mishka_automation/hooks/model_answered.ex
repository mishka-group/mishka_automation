# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.ModelAnswered do
  @moduledoc """
  Hears the owner's answer to "Use this model?" (`MishkaAutomation.Evals.UseModel.ask/2`), on
  `"automation:decision:answered"`: a yes puts the model to use as the person who said it, when it still
  passes, and the card says what came of it. A no changes nothing. Every other card passes.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 62}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.API
  alias MishkaAutomation.Evals.UseModel

  @impl true
  def call(%{site_id: site_id, actor: actor} = data) do
    case API.answer(UseModel.plugin(), data) do
      {:ok, %{key: key, answer: :approved}} ->
        {:reply, %{data | said: key |> UseModel.of_key(site_id, actor) |> put(actor)}}

      {:ok, _no} ->
        {:reply, %{data | said: gettext("Its model stays as it is")}}

      :other ->
        {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp put(nil, _actor), do: gettext("Its suite is gone, so nothing was changed")

  defp put(part, actor) do
    case UseModel.put(part, actor) do
      {:live, number} -> gettext("It is live with it as v{$n}", n: number)
      {:draft, why} -> gettext("It is in the draft. {$why}", why: shortened(why))
      {:jobs, jobs} -> gettext("Its job uses it now: {$jobs}", jobs: UseModel.job_names(jobs))
      {:kept, why} -> gettext("Nothing was changed. {$why}", why: shortened(why))
    end
  end

  # The card ends the line with a period of its own.
  defp shortened(why), do: String.trim_trailing(why, ".")
end
