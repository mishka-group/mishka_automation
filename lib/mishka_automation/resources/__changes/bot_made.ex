# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotMade do
  @moduledoc """
  What a new `MishkaAutomation.Bot` is made with, in its own transaction: its account
  (`MishkaAutomation.Bots.Account.make/4`), holding what its tools need, the workflow it runs as
  (`MishkaAutomation.Bots.Body.keep/2`), and the person who answers for it, its maker when none is
  given.

  Refused when a tool is not one a bot may have or not one its maker may use
  (`MishkaAutomation.Resources.Changes.BotIs.checked/2`).

  A workflow belongs to a project, so the first use of Automation on a site through a bot gives the site its
  first project, `MishkaAutomation.Project.default_name/0`, as the first workflow does
  (`MishkaAutomation.Resources.Changes.NewProject`). It starts with no member: making a bot gives nobody a
  role in a project.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Account, Body, Tools}
  alias MishkaAutomation.Project
  alias MishkaAutomation.Resources.Changes.BotIs

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> owned(context.actor)
    |> BotIs.checked(context.actor)
    |> Changeset.before_transaction(&housed/1)
    |> Changeset.before_action(&accounted/1, prepend?: true)
    |> Changeset.after_action(fn _changeset, bot ->
      with {:ok, _workflow} <- Body.keep(bot, context.actor),
           {:ok, _stands} <- Body.stand(bot, context.actor),
           do: {:ok, bot}
    end)
  end

  defp owned(changeset, actor) do
    case Changeset.get_attribute(changeset, :owner_id) do
      nil -> Changeset.force_change_attribute(changeset, :owner_id, actor && actor.id)
      _given -> changeset
    end
  end

  defp housed(%{valid?: true} = changeset) do
    with false <- Project.any?(changeset.tenant),
         {:error, error} <-
           MishkaAutomation.create_project(%{name: Project.default_name()},
             tenant: changeset.tenant,
             authorize?: false,
             context: Map.take(changeset.context, [:warn_on_transaction_hooks?])
           ) do
      Changeset.add_error(changeset, error)
    else
      _has_one -> changeset
    end
  end

  defp housed(changeset), do: changeset

  defp accounted(changeset) do
    id = Changeset.get_attribute(changeset, :id)
    name = Changeset.get_attribute(changeset, :name)
    tools = Changeset.get_attribute(changeset, :tools)

    case Account.make(id, name, changeset.tenant, Tools.permissions(tools)) do
      {:ok, account} -> Changeset.force_change_attribute(changeset, :account_id, account.id)
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end
end
