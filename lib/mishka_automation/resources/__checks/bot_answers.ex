# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Checks.BotAnswers do
  @moduledoc """
  Which items of a bot that others wrote a person may read (`MishkaAutomation.BotItem`): an answer holds what the bot's tools
  read, so they are for whoever may read the site's Knowledge and use every tool the bot had when it woke for it
  (`needs`). A master reads all of them.
  """

  use Ash.Policy.FilterCheck

  alias MishkaAutomation.Bots.Tools
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @knowledge ["admin:dashboard:automation:knowledge", "admin:api:automation:knowledge"]

  @impl true
  def describe(_opts), do: "the person may read what the bot's tools read"

  @impl true
  def filter(nil, _authorizer, _opts), do: expr(false)

  def filter(actor, _authorizer, _opts) do
    person = AccessPermissions.with_permissions(actor)

    cond do
      AdminSite.master?(person) -> expr(true)
      not AccessPermissions.match?(person, %{}, permissions: @knowledge) -> expr(false)
      true -> expr(fragment("? <@ ?::text[]", needs, ^Tools.held(person)))
    end
  end
end
