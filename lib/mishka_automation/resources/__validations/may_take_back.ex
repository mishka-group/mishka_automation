# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayTakeBack do
  @moduledoc """
  A given card is taken back by the person who gave it, or by one who reads every card of the
  site (`MishkaAutomation.Resources.Preparations.MayAnswer.reads_all?/1`: a master, or a holder of
  all of Automation). The person it was given to never takes it back: they answer it, or give it to
  another person. `may?/2` is the same question for a page that offers the button.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Preparations.MayAnswer

  @doc "Whether `actor` may take the given card `wait` back."
  @spec may?(map(), map() | nil) :: boolean()
  def may?(%{given_to_id: nil}, _actor), do: false
  def may?(%{given_to_id: id}, %{id: id}), do: false
  def may?(%{given_by_id: id}, %{id: id}), do: true
  def may?(_wait, actor), do: MayAnswer.reads_all?(actor)

  @impl true
  def validate(%{data: wait}, _opts, %{actor: actor}) do
    case may?(wait, actor) do
      true ->
        :ok

      false ->
        {:error,
         field: :given_to_id,
         message: gettext("Only the person who gave this card can take it back.")}
    end
  end
end
