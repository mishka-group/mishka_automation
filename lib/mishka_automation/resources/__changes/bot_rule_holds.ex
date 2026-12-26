# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotRuleHolds do
  @moduledoc """
  Who keeps a new `MishkaAutomation.BotRule`: a rule given to a bot of a team is the team's, so all its
  bots keep it. One more than `MishkaAutomation.Bots.Rules.most/0` is refused.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Mail, Rules}

  @impl true
  def change(changeset, _opts, _context), do: Changeset.before_action(changeset, &held/1)

  defp held(changeset) do
    changeset = shared(changeset)
    keeper = Map.new([:bot_id, :team_id], &{&1, Changeset.get_attribute(changeset, &1)})

    case Rules.full?(keeper, changeset.tenant) do
      false ->
        changeset

      true ->
        Changeset.add_error(changeset,
          field: :text,
          message:
            gettext("It keeps {$most} rules already. Take one away first.", most: Rules.most())
        )
    end
  end

  defp shared(changeset) do
    with bot_id when is_binary(bot_id) <- Changeset.get_attribute(changeset, :bot_id),
         team_id when is_binary(team_id) <- Mail.team_of(bot_id, changeset.tenant) do
      Changeset.force_change_attributes(changeset, %{bot_id: nil, team_id: team_id})
    else
      _on_its_own -> changeset
    end
  end
end
