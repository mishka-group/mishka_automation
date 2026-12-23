# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.KnowledgeUnused do
  @moduledoc """
  Refuses to remove a `MishkaAutomation.ModelProvider`, or a `MishkaAutomation.Model` of one, that
  its site's Knowledge works with, naming what uses it: the space that is live or building
  (`MishkaAutomation.KnowledgeSpace`, its settings' `provider` and its `model`), the reranker the
  site picked (`MishkaAutomation.Knowledge.Reranker`) and its model for voice notes
  (`MishkaAutomation.Knowledge.VoiceModel`). Without it, search would quietly go back to
  words alone.

  One read of the site's spaces (two at most), without authorization, since what a person may not
  see still uses it, and one of the model's provider only when one of them names a
  model of that id; the last two are read from memory.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Knowledge.{Reranker, VoiceModel}
  alias MishkaAutomation.{KnowledgeSpace, Model, ModelProvider}

  @impl true
  def validate(%{data: %{site_id: site_id} = record}, _opts, _context) do
    KnowledgeSpace
    |> Ash.Query.filter(state in [:building, :live])
    |> Ash.Query.select([:id, :model, :settings, :state])
    |> Ash.Query.sort(state: :asc)
    |> Ash.read(authorize?: false, tenant: site_id, page: false)
    |> case do
      {:ok, spaces} ->
        spaces
        |> Enum.map(&{:space, &1})
        |> Kernel.++(picked(:reranker, Reranker.site(site_id)))
        |> Kernel.++(picked(:voice, VoiceModel.site(site_id)))
        |> Enum.filter(fn {_kind, %{settings: settings}} -> is_binary(settings["provider"]) end)
        |> using(record)
        |> unused(record)

      {:error, error} ->
        {:error, error}
    end
  end

  defp picked(_kind, nil), do: []
  defp picked(kind, picked), do: [{kind, picked}]

  defp using(users, %ModelProvider{slug: slug}), do: on(users, slug)

  defp using(users, %Model{model_id: id, provider_id: provider_id, site_id: site_id}) do
    case Enum.filter(users, fn {_kind, %{model: model}} -> model == id end) do
      [] ->
        []

      named ->
        provider = Ash.get!(ModelProvider, provider_id, authorize?: false, tenant: site_id)
        on(named, provider.slug)
    end
  end

  defp on(users, slug),
    do: Enum.filter(users, fn {_kind, %{settings: settings}} -> settings["provider"] == slug end)

  defp unused([], _record), do: :ok

  defp unused(users, record) do
    message =
      users
      |> Enum.map(&said(&1, record))
      |> Kernel.++([gettext("Pick another in Settings, Knowledge, or turn it off there first.")])
      |> Enum.join(" ")

    {:error, field: :id, message: message}
  end

  defp said({:space, %{model: model}}, %ModelProvider{}),
    do: gettext("The Knowledge space \"{$model}\" embeds with this provider.", model: model)

  defp said({:reranker, %{model: model}}, %ModelProvider{}),
    do: gettext("Knowledge's reranker \"{$model}\" uses this provider.", model: model)

  defp said({:voice, %{model: model}}, %ModelProvider{}),
    do:
      gettext("Knowledge writes voice notes out with \"{$model}\" of this provider.",
        model: model
      )

  defp said({:space, %{model: model}}, %Model{}),
    do: gettext("The Knowledge space \"{$model}\" embeds with this model.", model: model)

  defp said({:reranker, _picked}, %Model{}),
    do: gettext("Knowledge's reranker is this model.")

  defp said({:voice, _picked}, %Model{}),
    do: gettext("Knowledge writes voice notes out with this model.")
end
