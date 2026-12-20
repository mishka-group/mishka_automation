# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.ShareCard do
  @moduledoc """
  The card being answered is a share request's (`purpose: :share`, `MishkaAutomation.Knowledge.ShareCard`)
  and the actor may share notes (`MishkaAutomation.Knowledge.Share.may_share?/1`): a person who
  decides sharing answers it from Knowledge without the Decisions page or the workflow area
  (#235). Any other kind of card is not theirs to answer by this check.

      bypass action([:answer, :master_answer]) do
        authorize_if MishkaAutomation.Resources.Checks.ShareCard
      end

  `MishkaAutomation.Resources.Validations.MayAnswer` still checks the answer against the card's
  audience, so a card that asks one person is that person's alone.
  """

  use Ash.Policy.SimpleCheck

  alias MishkaAutomation.Knowledge.Share

  @impl true
  def describe(_opts), do: "the card is a share request's and the actor may share notes"

  @impl true
  def match?(actor, %{subject: %Ash.Changeset{data: %{purpose: :share}}}, _opts),
    do: Share.may_share?(actor)

  def match?(_actor, _context, _opts), do: false
end
