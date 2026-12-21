# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ModelSetup do
  @moduledoc """
  What `MishkaAutomation.Model`'s writes check and fill:

    * a new model that is not `added_by_hand?` is one its provider's plugin lists
      (`models/1`, `MishkaAutomation.AI.Provider`), and takes the name the plugin gives it unless
      one is typed; a model added by hand is named by its id unless one is typed. The provider is
      read once, in the row's site;
    * the `off` argument turns it off now, or on again.

  Each refusal is one sentence under its field.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Changeset
  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{ModelProvider, Plugins}

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> listed()
    |> off()
  end

  defp listed(%{action_type: :create} = changeset) do
    id = Changeset.get_attribute(changeset, :model_id)

    case Changeset.get_attribute(changeset, :added_by_hand?) do
      true -> unless_given(changeset, :name, id)
      _listed -> from_plugin(changeset, id)
    end
  end

  defp listed(changeset), do: changeset

  defp from_plugin(changeset, id) do
    with {:ok, provider} <- provider(changeset),
         {:ok, module} <- Plugins.fetch(:model_providers, provider.kind),
         %{} = model <-
           provider |> ModelProvider.as_map() |> module.models() |> Enum.find(&(&1.id == id)) do
      unless_given(changeset, :name, model.name)
    else
      _not_listed ->
        refuse(
          changeset,
          :model_id,
          gettext("This provider does not list this model. Add it by hand with its id.")
        )
    end
  end

  defp provider(changeset) do
    site_id = changeset.to_tenant || Changeset.get_attribute(changeset, :site_id)

    case {Changeset.get_attribute(changeset, :provider_id), site_id} do
      {id, site_id} when is_binary(id) and is_binary(site_id) ->
        ModelProvider
        |> Ash.Query.filter(id == ^id)
        |> Ash.read_one(authorize?: false, tenant: site_id)
        |> case do
          {:ok, %ModelProvider{} = provider} -> {:ok, provider}
          _none -> :error
        end

      _none ->
        :error
    end
  end

  defp off(changeset) do
    case {Changeset.get_argument(changeset, :off), changeset.data.off_at} do
      {true, nil} -> Changeset.force_change_attribute(changeset, :off_at, DateTime.utc_now())
      {false, _when} -> Changeset.force_change_attribute(changeset, :off_at, nil)
      _same -> changeset
    end
  end

  defp unless_given(changeset, field, value) do
    case Changeset.get_attribute(changeset, field) do
      nil -> Changeset.force_change_attribute(changeset, field, value)
      _given -> changeset
    end
  end

  defp refuse(changeset, field, message),
    do: Changeset.add_error(changeset, InvalidAttribute.exception(field: field, message: message))
end
