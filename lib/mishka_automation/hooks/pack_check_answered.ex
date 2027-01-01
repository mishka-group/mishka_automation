# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.PackCheckAnswered do
  @moduledoc """
  Hears the second person's answer about a check of security that somebody wants weaker
  (`MishkaAutomation.Resources.Changes.SetPackCheck`, #420), on `"automation:decision:answered"`: a yes
  does what was asked, a no leaves the check as it is. Every other card passes.
  """

  use MishkaInstaller.Event.Hook,
    event: "automation:decision:answered",
    initial: %{priority: 62}

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{API, CheckPack}
  alias MishkaAutomation.Resources.Changes.SetPackCheck

  @impl true
  def call(%{site_id: site_id, actor: actor} = data) do
    with {:ok, %{key: key, answer: answer}} <- API.answer(SetPackCheck.plugin(), data),
         {id, check_id} <- SetPackCheck.card_of(key),
         {:ok, pack} <- Ash.get(CheckPack, id, tenant: site_id, authorize?: false),
         yes? = answer == :approved,
         {:ok, _told} <- told(pack, %{check_id: check_id, yes: yes?}, actor) do
      {:reply, %{data | said: said(yes?)}}
    else
      _other -> {:reply, data}
    end
  end

  def call(data), do: {:reply, data}

  defp told(pack, params, actor) do
    pack
    |> Ash.Changeset.for_update(:check_agreed, params,
      actor: actor,
      tenant: pack.site_id,
      authorize?: false
    )
    |> Ash.update()
  end

  defp said(true), do: gettext("The check is set as asked")
  defp said(false), do: gettext("The check stays as it is")
end
