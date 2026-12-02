# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.GivenMayAnswer do
  @moduledoc """
  A card is given only to a person who may answer it (#30, "Only people who may answer this kind
  of card are listed."): the person named by the `:to_id` argument, of the card's site or a master,
  is asked the rule of `MishkaAutomation.Resources.Validations.MayAnswer`.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Resources.Validations.MayAnswer

  @impl true
  def validate(changeset, _opts, context) do
    to_id = Ash.Changeset.get_argument(changeset, :to_id)
    person = person(to_id, changeset.data.site_id)

    cond do
      person == nil -> refuse()
      context.actor && person.id == context.actor.id -> refuse()
      MayAnswer.may?(changeset, person) -> :ok
      true -> refuse()
    end
  end

  defp person(nil, _site_id), do: nil

  defp person(id, site_id) do
    MishkaCmsCore.Accounts.User
    |> Ash.Query.filter(id == ^id and (is_nil(site_id) or site_id == ^site_id))
    |> Ash.Query.load(permissions: [:name])
    |> Ash.read_one(authorize?: false, tenant: nil)
    |> case do
      {:ok, %{} = user} -> user
      _none -> nil
    end
  end

  defp refuse,
    do:
      {:error,
       field: :to_id, message: gettext("Only people who may answer this card can get it.")}
end
