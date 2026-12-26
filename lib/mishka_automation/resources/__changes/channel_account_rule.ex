# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelAccountRule do
  @moduledoc """
  A person changes what the people of a chat may do with the site, or what goes out there by itself
  (`MishkaAutomation.ChannelAccount`, `:rule`): the rule that is given takes the place of its own, and the others stay
  (`MishkaAutomation.Channels.Rules`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Channels.Rules

  @impl true
  def change(%{data: account} = changeset, _opts, _context) do
    given =
      for rule <- Rules.names(),
          said = Changeset.get_argument(changeset, rule),
          into: %{},
          do: {rule, said}

    case account |> Rules.of() |> Map.from_struct() |> Map.merge(given) |> Rules.builder() do
      {:ok, rules} ->
        Changeset.force_change_attribute(changeset, :rules, Rules.kept(rules))

      {:error, _errors} ->
        Changeset.add_error(changeset,
          field: :rules,
          message: gettext("Pick one of the list, or a number inside its bounds.")
        )
    end
  end
end
