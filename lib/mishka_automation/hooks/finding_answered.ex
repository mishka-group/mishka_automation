# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.FindingAnswered do
  @moduledoc """
  Hears the second person's answer to "Ask to mark it as known"
  (`MishkaAutomation.Resources.Changes.AskKnown`, #337), on `"automation:decision:answered"`: a yes
  makes the finding known and lets the run go on when nothing else keeps it, a no leaves it new.
  Every other card passes.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 61}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{API, Finding}
  alias MishkaAutomation.Resources.Changes.AskKnown

  @impl true
  def call(%{site_id: site_id, actor: actor} = data) do
    with {:ok, %{key: id, answer: answer}} <- API.answer(AskKnown.plugin(), data),
         {:ok, %{state: :open} = finding} <-
           Ash.get(Finding, id, tenant: site_id, authorize?: false),
         {:ok, told} <- told(finding, answer == :approved, actor) do
      {:reply, %{data | said: said(told)}}
    else
      _other -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp told(finding, yes?, actor) do
    finding
    |> Ash.Changeset.for_update(:agreed, %{yes: yes?},
      actor: actor,
      tenant: finding.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  defp said(%{seen: :known} = finding) do
    case Ash.Resource.get_metadata(finding, :released) do
      :released -> gettext("It is known now, and its run goes on")
      :waits -> gettext("It is known now. Its run still waits for its own card")
      _nothing -> gettext("It is known now")
    end
  end

  defp said(_new), do: gettext("It stays new, and its run still waits")
end
