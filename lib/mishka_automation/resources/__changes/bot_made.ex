# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BotMade do
  @moduledoc """
  What a new `MishkaAutomation.Bot` is made with, in its own transaction: its account
  (`MishkaAutomation.Bots.Account.make/4`), holding what its tools need, the workflow it runs as
  (`MishkaAutomation.Bots.Body.keep/2`), and the person who answers for it, its maker when none is
  given.

  Its first tools (`tools`) become `MishkaAutomation.BotTool`s: one that only reads runs alone, any other asks
  first. Refused when a tool is not one a bot may have or not one its maker may use
  (`MishkaAutomation.Bots.Tools`).

  A workflow belongs to a project, so the first use of Automation on a site through a bot gives the site its
  first project, `MishkaAutomation.Project.default_name/0`, as the first workflow does
  (`MishkaAutomation.Resources.Changes.NewProject`). It starts with no member: making a bot gives nobody a
  role in a project.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Bots.{Account, Body, Tools}
  alias MishkaAutomation.{BotTool, Project}
  alias MishkaAutomation.Resources.Changes.BotIs
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> owned(context.actor)
    |> BotIs.checked()
    |> given(context.actor)
    |> Changeset.before_transaction(&housed/1)
    |> Changeset.before_action(&accounted/1, prepend?: true)
    |> Changeset.after_action(fn changeset, bot ->
      with :ok <- tools(changeset, bot, context.actor),
           {:ok, _workflow} <- Body.keep(bot, context.actor),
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

  # The tools it is made with: a bot may have each, and its maker may use it themselves.
  defp given(changeset, person) do
    names = names(changeset)
    site_id = changeset.tenant

    cond do
      names == [] ->
        changeset

      unknown = Enum.find(names, &(&1 not in Enum.map(Tools.all(site_id), fn t -> t.name end))) ->
        refused(changeset, gettext_noop("A bot cannot have the tool {$tool}."), unknown)

      beyond = names |> Tools.beyond(with_rights(person), site_id) |> List.first() ->
        refused(
          changeset,
          gettext_noop("You may not use {$tool} yourself, so you cannot give it to a bot."),
          beyond
        )

      true ->
        changeset
    end
  end

  defp names(changeset),
    do: changeset |> Changeset.get_argument(:tools) |> List.wrap() |> Enum.uniq()

  defp with_rights(nil), do: nil
  defp with_rights(person), do: AccessPermissions.with_permissions(person)

  defp refused(changeset, sentence, tool),
    do:
      Changeset.add_error(changeset,
        field: :tools,
        message: plain("default", sentence, tool: tool)
      )

  defp tools(changeset, bot, person) do
    known = Tools.all(bot.site_id)

    changeset
    |> names()
    |> Enum.map(
      &%{
        bot_id: bot.id,
        name: &1,
        policy: Tools.first_policy(&1, known),
        given_by_id: person && person.id
      }
    )
    |> Ash.bulk_create(BotTool, :made_with,
      tenant: bot.site_id,
      authorize?: false,
      return_errors?: true,
      notify?: true
    )
    |> case do
      %Ash.BulkResult{status: :success} -> :ok
      %Ash.BulkResult{errors: errors} -> {:error, errors}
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
    needs = changeset |> names() |> Tools.permissions()

    case Account.make(id, name, changeset.tenant, needs) do
      {:ok, account} -> Changeset.force_change_attribute(changeset, :account_id, account.id)
      {:error, error} -> Changeset.add_error(changeset, error)
    end
  end
end
