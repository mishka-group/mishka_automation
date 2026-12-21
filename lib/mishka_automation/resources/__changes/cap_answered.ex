# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.CapAnswered do
  @moduledoc """
  What answering a cap's card does (#272, `MishkaAutomation.Spend.CapCard`), in the answer's own
  transaction, as the person who answered: the amount they typed, checked with the card's own form
  (more than the cap that was reached), becomes the cap of the budget
  (`MishkaAutomation.Budget :change`) or of the provider (`MishkaAutomation.ModelProvider :update`),
  whose policies say whether they may; a refusal is its sentence, and the card still waits. The next
  call goes, since the gate reads the cap on each.

  A reject leaves the cap. An answer with no amount, and "Ask for changes", are refused. Any other
  card is left alone.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.{Budget, ModelProvider, Schema, Scope, Spend}
  alias MishkaAutomation.Resources.Changes.Helpers

  @impl true
  def change(%{data: %{purpose: :cap}} = changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, wait ->
      decide(wait, context.actor)
    end)
  end

  def change(changeset, _opts, _context), do: changeset

  defp decide(%{answer_kind: :rejected} = wait, _actor), do: {:ok, wait}

  defp decide(%{answer_kind: :answered, answer: %{"answer" => %{} = typed}} = wait, actor) do
    with {:ok, form} <- Schema.builder(wait.decision["form"]),
         {:ok, %{"cap" => cap}} <- Schema.cast(form, typed),
         {:ok, _raised} <- raised(wait, cap, actor) do
      {:ok, wait}
    else
      {:error, [%{message: message} | _errors]} -> Helpers.refuse_answer(message)
      {:error, %Ash.Error.Forbidden{}} -> Helpers.refuse_answer(may_not(wait.decision))
      {:error, error} -> {:error, error}
    end
  end

  defp decide(_wait, _actor),
    do:
      Helpers.refuse_answer(gettext("Type the new cap, or reject it to leave the cap as it is."))

  defp raised(%{site_id: site_id, decision: %{"budget_id" => id}}, cap, actor) do
    with {:ok, budget} <- found(Budget, id, site_id),
         do: Scope.update(budget, :change, %{cap: Decimal.new("#{cap}")}, actor)
  end

  defp raised(%{site_id: site_id, decision: %{"provider_id" => id}}, cap, actor) do
    with {:ok, provider} <- found(ModelProvider, id, site_id),
         do:
           Scope.update(
             provider,
             :update,
             %{limits: Map.put(provider.limits || %{}, "cap", cap)},
             actor
           )
  end

  defp found(resource, id, site_id) do
    case Ash.get(resource, id, tenant: site_id, authorize?: false) do
      {:ok, record} -> {:ok, record}
      _gone -> Helpers.refuse_answer(gettext("What this card is about is not here any more."))
    end
  end

  defp may_not(%{"budget_id" => _id}), do: Spend.raise_refused(nil, nil)

  defp may_not(_provider),
    do: gettext("Only those who set up the model providers may raise this cap.")
end
