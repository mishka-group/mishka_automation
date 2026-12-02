# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.CardForm do
  @moduledoc """
  What the Decisions page's card forms share (`GiveForm`, `RejectForm`, `ChangesForm` of
  `MishkaAutomation.Decisions`): the card read again as the person, and a refusal of the card's
  action drawn under the form field it names.

  A card is read from the person's waiting deck (`MishkaAutomation.Wait`'s `:deck_waiting`), so a
  card they may not answer, or one answered meanwhile, is not found, and its action runs in the
  card's own site (a master on All sites too).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Changes.InvalidAttribute

  @doc "The open card `id` that `actor` may answer, or a refusal above the form."
  @spec card(String.t() | nil, map()) :: {:ok, MishkaAutomation.Wait.t()} | {:error, term()}
  def card(id, actor) when is_binary(id) and is_map(actor) do
    opts = [actor: actor, tenant: actor.site_id]

    MishkaAutomation.Wait
    |> Ash.Query.for_read(:deck_waiting, %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read(opts ++ [page: false])
    |> case do
      {:ok, [card | _]} -> {:ok, card}
      _none -> {:error, gone()}
    end
  end

  def card(_id, _actor), do: {:error, gone()}

  @doc "The options the card's action runs with, as `actor` in the card's site."
  @spec opts(MishkaAutomation.Wait.t(), map()) :: keyword()
  def opts(card, actor), do: [actor: actor, tenant: card.site_id]

  @doc """
  The refusal `error` of a card's action as errors of the form `resource`: an error that names one
  of its fields stays under it, any other is one sentence above the form.
  """
  @spec refused(term(), module()) :: [Exception.t()]
  def refused(%{errors: [_ | _] = errors}, resource),
    do: Enum.flat_map(errors, &refused(&1, resource))

  def refused(%{field: field, message: message}, resource)
      when is_atom(field) and is_binary(message),
      do: [under(resource, field, message)]

  def refused(%{fields: [field | _], message: message}, resource)
      when is_atom(field) and is_binary(message),
      do: [under(resource, field, message)]

  def refused(%{message: message}, resource) when is_binary(message),
    do: [under(resource, nil, message)]

  def refused(_error, resource),
    do: [under(resource, nil, gettext("This card could not be answered."))]

  defp under(resource, field, message) do
    case field && Ash.Resource.Info.attribute(resource, field) do
      %{name: name} -> InvalidAttribute.exception(field: name, message: message)
      _none -> InvalidAttribute.exception(field: :base, message: message)
    end
  end

  defp gone,
    do:
      InvalidAttribute.exception(
        field: :base,
        message: gettext("This card is not here any more.")
      )
end
