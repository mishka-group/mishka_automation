# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.GivenMayAnswer do
  @moduledoc """
  A card is given only to a person who may answer it (#30, "Only people who may answer this kind
  of card are listed."): the person named by the `:to_id` argument, of the card's site or a master,
  is asked the rule the answer is checked against (`MishkaAutomation.Decisions.Audience.may?/2`,
  one query).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Decisions.Audience

  @impl true
  def validate(changeset, _opts, context) do
    to_id = Ash.Changeset.get_argument(changeset, :to_id)

    cond do
      is_nil(to_id) -> refuse()
      context.actor && to_id == context.actor.id -> refuse()
      Audience.may?(changeset.data, to_id) -> :ok
      true -> refuse()
    end
  end

  defp refuse,
    do:
      {:error,
       field: :to_id, message: gettext("Only people who may answer this card can get it.")}
end
