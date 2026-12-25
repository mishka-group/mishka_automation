# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Decisions.CardForm do
  @moduledoc """
  What the Decisions page's card forms share (`GiveForm`, `RejectForm`, `ChangesForm` of
  `MishkaAutomation.Decisions`): the card read again as the person, and a refusal of the card's
  action drawn under the form field it names.

  A card is read from the person's waiting deck (`MishkaAutomation.Wait`'s `:deck_waiting`), and its
  action runs in the card's own site. A master reads and answers a card of any site, whatever site
  they picked (`everywhere/1`, `answering/2`), so a link to it opens. One that is not there any more is
  looked for among the person's answered and ended cards, so the form says what became of it
  (`settled_text/2`); a card they may not answer is not found.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.Decisions.Card
  alias MishkaAutomation.People
  alias MishkaCmsCore.Accounts.AdminSite

  @doc """
  `actor` as who a card is looked up for by its id: a master who picked a site as on All sites, anyone
  else as they are.
  """
  @spec everywhere(map()) :: map()
  def everywhere(actor),
    do: if(AdminSite.master?(actor), do: %{actor | site_id: nil}, else: actor)

  @doc "`actor` as who acts on `card`: as they are in the site they picked, else `everywhere/1`."
  @spec answering(map(), MishkaAutomation.Wait.t()) :: map()
  def answering(%{site_id: site_id} = actor, %{site_id: site_id}), do: actor
  def answering(actor, _card_of_another_site), do: everywhere(actor)

  @doc """
  The open card `id` that `actor` may answer, or a refusal above the form: who answered it
  meanwhile, that it ended, or that it is not here any more.
  """
  @spec card(String.t() | nil, map()) :: {:ok, MishkaAutomation.Wait.t()} | {:error, term()}
  def card(id, actor) when is_binary(id) and is_map(actor) do
    case on_deck(:deck_waiting, id, actor) do
      nil -> {:error, settled(id, actor)}
      card -> {:ok, card}
    end
  end

  def card(_id, _actor), do: {:error, gone()}

  defp on_deck(action, id, actor) do
    actor = everywhere(actor)
    opts = [actor: actor, tenant: actor.site_id]

    MishkaAutomation.Wait
    |> Ash.Query.for_read(action, %{}, opts)
    |> Ash.Query.filter(id == ^id)
    |> Ash.read(opts ++ [page: false])
    |> case do
      {:ok, [card | _]} -> card
      _none -> nil
    end
  end

  defp settled(id, actor) do
    case on_deck(:deck_answered, id, actor) || on_deck(:deck_expired, id, actor) do
      nil -> gone()
      card -> above(settled_text(card, actor))
    end
  end

  @doc "Whether `card`, as a page read it, still waits for an answer. One read; false for nil."
  @spec waits?(map() | nil) :: boolean()
  def waits?(%{id: id, site_id: site_id}) do
    MishkaAutomation.Wait
    |> Ash.Query.filter(id == ^id and state == :open)
    |> Ash.exists?(tenant: site_id, authorize?: false)
  end

  def waits?(nil), do: false

  @doc """
  What `actor` is told of a `card` that waits no more: that they, or who else, answered it, a master
  named as they may see them (`MishkaAutomation.People.by_id/2`, one query), or that it ended.
  """
  @spec settled_text(MishkaAutomation.Wait.t(), map()) :: String.t()
  def settled_text(%{state: :answered, answered_by_id: id}, %{id: id}),
    do: gettext("You answered this card already.")

  def settled_text(%{state: :answered, answered_by_id: id}, actor) when is_binary(id) do
    case People.by_id([id], actor) do
      %{^id => %{name: name}} -> gettext("{$who} answered this card already.", who: name)
      _gone -> gettext("This card was answered already.")
    end
  end

  def settled_text(%{state: :answered}, _actor), do: gettext("This card was answered already.")

  def settled_text(%{state: :taken_back} = card, _actor), do: Card.taken_back_text(card) <> "."

  def settled_text(%{state: :cancelled, decision: %{"gone" => _server}} = card, _actor),
    do: Card.gone_text(card) <> "."

  def settled_text(%{state: :cancelled, decision: %{"withdrawn" => _why}} = card, _actor),
    do: Card.gone_text(card) <> "."

  def settled_text(_ended, _actor), do: gettext("This card ended with no answer.")

  @doc """
  The refusal `error` of a card's action as errors of the form `resource`: an error that names one
  of its fields stays under it, any other is one sentence above the form.
  """
  @spec refused(term(), module()) :: [Exception.t()]
  def refused(%{errors: [_ | _] = errors}, resource),
    do: Enum.flat_map(errors, &refused(&1, resource))

  def refused(%{field: field, message: message} = error, resource)
      when is_atom(field) and is_binary(message),
      do: [under(resource, field, filled(error))]

  def refused(%{fields: [field | _], message: message} = error, resource)
      when is_atom(field) and is_binary(message),
      do: [under(resource, field, filled(error))]

  def refused(%{message: message} = error, resource) when is_binary(message),
    do: [under(resource, nil, filled(error))]

  def refused(_error, resource),
    do: [under(resource, nil, gettext("This card could not be answered."))]

  # The error's own sentence with its `%{...}` placeholders filled from its vars, so a refusal of
  # Ash's own (an atom out of its list) never shows raw placeholder text.
  defp filled(error),
    do: MishkaGervaz.Errors.translate_error(error.message, Map.get(error, :vars))

  defp under(resource, field, message) do
    case field && Ash.Resource.Info.attribute(resource, field) do
      %{name: name} -> InvalidAttribute.exception(field: name, message: message)
      _none -> above(message)
    end
  end

  @doc "The refusal of a card that is not open any more: \"This card is not here any more.\""
  @spec gone() :: Exception.t()
  def gone, do: above(gettext("This card is not here any more."))

  defp above(message), do: InvalidAttribute.exception(field: :base, message: message)
end
