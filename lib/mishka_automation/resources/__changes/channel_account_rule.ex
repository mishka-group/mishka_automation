# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.ChannelAccountRule do
  @moduledoc """
  A person changes what the people of a chat may do with the site, or what goes out there by itself
  (`MishkaAutomation.ChannelAccount`, `:rule`): the rule that is given takes the place of its own, and the others stay
  (`MishkaAutomation.Channels.Rules`). `keep_days`, how long the messages are kept, is the account's own and goes the
  same way. "A role there" is refused on a platform that tells nobody's roles.

  The action locks the row first (`get_and_lock_for_update`), so of two people who change two rules at once neither
  loses theirs.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Channels.{Accounts, Rules}

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &ruled/1)

  defp ruled(%{data: account} = changeset) do
    given =
      for rule <- Rules.names(),
          said = Changeset.get_argument(changeset, rule),
          into: %{},
          do: {rule, said}

    changeset = kept_for(changeset, Changeset.get_argument(changeset, :keep_days))

    case account |> Rules.of() |> Rules.kept() |> changed(given) |> Rules.builder() do
      {:ok, rules} ->
        changeset
        |> Changeset.force_change_attribute(:rules, Rules.kept(rules))
        |> told_roles(account, given)

      {:error, _errors} ->
        Changeset.add_error(changeset,
          field: :rules,
          message: gettext("Pick one of the list, or a number inside its bounds.")
        )
    end
  end

  defp changed(rules, given),
    do: Map.merge(rules, Map.new(given, fn {k, v} -> {to_string(k), v} end))

  defp kept_for(changeset, nil), do: changeset

  defp kept_for(changeset, days),
    do: Changeset.force_change_attribute(changeset, :keep_days, days)

  defp told_roles(changeset, account, given) do
    if "role" in [given[:ask], given[:work]] and not Accounts.roles?(account),
      do:
        Changeset.add_error(changeset,
          field: :rules,
          message: gettext("This chat tells nobody's roles, so no rule can go by one.")
        ),
      else: changeset
  end
end
