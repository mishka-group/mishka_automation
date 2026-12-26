# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotIs do
  @moduledoc """
  A change of who a `MishkaAutomation.Bot` is or of its limits, carried in the same transaction to its
  account (its new name) and to the workflow it runs as
  (`MishkaAutomation.Bots.Body.keep/2`), so its next wake uses it. One that lets it wake more often lets
  what was put off begin (`MishkaAutomation.Bots.Wakes.again/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Account, Body, Levels, Teams, Wakes}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> checked()
    |> Changeset.after_action(&carried(&1, &2, context.actor))
  end

  @doc "Refuses an owner who is a bot, a level that has to be earned, and one above its team's."
  @spec checked(Changeset.t()) :: Changeset.t()
  def checked(changeset), do: changeset |> answered_for() |> earned() |> leveled()

  defp answered_for(changeset) do
    owner_id = Changeset.get_attribute(changeset, :owner_id)

    case Changeset.changing_attribute?(changeset, :owner_id) and Account.bot?(owner_id) do
      true ->
        Changeset.add_error(changeset,
          field: :owner_id,
          message: gettext("A person answers for a bot, not another bot.")
        )

      false ->
        changeset
    end
  end

  # A level above its start is earned: only the answer to a request to go up gives it.
  defp earned(changeset) do
    level = Changeset.get_attribute(changeset, :level)

    settable? =
      case changeset do
        %{action_type: :create} -> level <= Levels.start()
        %{data: bot} -> Levels.settable?(bot, level)
      end

    if settable?,
      do: changeset,
      else: Changeset.add_error(changeset, field: :level, message: Levels.earned())
  end

  defp leveled(changeset) do
    level = Changeset.get_attribute(changeset, :level)

    with true <-
           Changeset.changing_attribute?(changeset, :level) or changeset.action_type == :create,
         %{level: most} when level > most <-
           Teams.get(Changeset.get_attribute(changeset, :team_id), changeset.to_tenant) do
      Changeset.add_error(changeset,
        field: :level,
        message:
          plain(
            "default",
            gettext_noop("Its team works at level {$level}, so it cannot work at a higher one."),
            level: most
          )
      )
    else
      _fits -> changeset
    end
  end

  defp carried(changeset, bot, person) do
    with :ok <- renamed(changeset, bot),
         {:ok, _workflow} <- Body.keep(bot, person) do
      if Changeset.changing_attribute?(changeset, :wakes_a_day), do: Wakes.again(bot)
      {:ok, bot}
    end
  end

  defp renamed(changeset, bot) do
    case Changeset.changing_attribute?(changeset, :name) do
      true -> Account.rename(bot.account_id, bot.name, bot.site_id)
      false -> :ok
    end
  end
end
