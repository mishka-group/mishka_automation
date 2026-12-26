# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotIs do
  @moduledoc """
  A change of who a `MishkaAutomation.Bot` is or what it may use, carried in the same transaction to its
  account (its new name, and what its tools need and nothing else) and to the workflow it runs as
  (`MishkaAutomation.Bots.Body.keep/2`), so its next wake uses it. One that lets it wake more often lets
  what was put off begin (`MishkaAutomation.Bots.Wakes.again/1`).
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Account, Body, Teams, Tools, Wakes}

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> checked(context.actor)
    |> Changeset.after_action(&carried(&1, &2, context.actor))
  end

  @doc """
  Refuses a tool a bot may not have, one added that `person` may not use themselves, an owner who is a
  bot, and a level above the one of its team.
  """
  @spec checked(Changeset.t(), map() | nil) :: Changeset.t()
  def checked(changeset, person) do
    before = Map.get(changeset.data, :tools) || []
    added = (Changeset.get_attribute(changeset, :tools) || []) -- before

    changeset
    |> unknown(added -- Tools.all())
    |> beyond(Tools.beyond(added, person))
    |> answered_for()
    |> leveled()
  end

  defp unknown(changeset, []), do: changeset

  defp unknown(changeset, [tool | _more]),
    do: refused(changeset, gettext_noop("A bot cannot have the tool {$tool} yet."), tool)

  defp beyond(changeset, []), do: changeset

  defp beyond(changeset, [tool | _more]),
    do:
      refused(
        changeset,
        gettext_noop("You may not use {$tool} yourself, so you cannot give it to a bot."),
        tool
      )

  defp refused(%{errors: [_one | _more]} = changeset, _sentence, _tool), do: changeset

  defp refused(changeset, sentence, tool),
    do:
      Changeset.add_error(changeset,
        field: :tools,
        message: plain("default", sentence, tool: tool)
      )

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
         :ok <- allowed(changeset, bot),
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

  defp allowed(changeset, bot) do
    case Changeset.changing_attribute?(changeset, :tools) do
      true -> Account.open(bot.account_id, bot.site_id, Tools.permissions(bot.tools))
      false -> :ok
    end
  end
end
