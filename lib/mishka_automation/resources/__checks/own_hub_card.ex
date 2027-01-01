# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.OwnHubCard do
  @moduledoc """
  The card being answered is an MCP hub call's that asks the actor (`purpose: :hub`, `asked`
  naming `user:<actor id>`, `MishkaAutomation.Hub.Call`): the person whose agent made the call
  answers it, without the Decisions page or the workflow area (#176). Only their own: a card of
  someone else's agent, or any other kind of card, is not theirs to answer by this check. The card the
  page editor's assistant asks the person whose message it answers (`assistant_for`,
  `MishkaAutomation.AI.Assistant.Card`) is their own in the same way: they may edit the page, whatever
  they may do in Automation.

      bypass action(:answer) do
        authorize_if MishkaAutomation.Resources.Checks.OwnHubCard
      end

  `MishkaAutomation.Resources.Validations.MayAnswer` still checks the answer itself.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts),
    do: "the card is an MCP hub call's or their assistant's that asks the actor"

  @impl true
  def match?(%{id: id}, %{subject: %Ash.Changeset{data: %{purpose: :hub, asked: asked}}}, _opts)
      when is_binary(id) and is_list(asked),
      do: ("user:" <> id) in asked

  def match?(
        %{id: id},
        %{subject: %Ash.Changeset{data: %{decision: %{"assistant_for" => id}, asked: asked}}},
        _opts
      )
      when is_binary(id) and is_list(asked),
      do: ("user:" <> id) in asked

  def match?(_actor, _context, _opts), do: false
end
