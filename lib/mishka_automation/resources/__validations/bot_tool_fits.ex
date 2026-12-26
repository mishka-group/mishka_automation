# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.BotToolFits do
  @moduledoc """
  Whether a bot may have the tool of a `MishkaAutomation.BotTool`: one a bot may be given at all
  (`MishkaAutomation.Bots.Tools.for_bots?/2`), and one the person may use themselves. A policy that only tightens
  (`:never`) asks nothing, so whoever manages bots may always stop a tool.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Bots.Tools
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @impl true
  def validate(changeset, _opts, context) do
    name = Changeset.get_attribute(changeset, :name)
    policy = Changeset.get_attribute(changeset, :policy)
    stops? = changeset.action_type == :update and policy == :never

    if stops?, do: :ok, else: fits(name, changeset.tenant, context.actor)
  end

  defp fits(name, site_id, person) do
    person = person && AccessPermissions.with_permissions(person)

    cond do
      not is_binary(name) ->
        :ok

      not Tools.for_bots?(name, site_id) ->
        refused(gettext_noop("A bot cannot have the tool {$tool}."), name)

      Tools.beyond([name], person, site_id) != [] ->
        refused(
          gettext_noop("You may not use {$tool} yourself, so you cannot give it to a bot."),
          name
        )

      true ->
        :ok
    end
  end

  defp refused(sentence, name),
    do: {:error, field: :name, message: plain("default", sentence, tool: name)}
end
