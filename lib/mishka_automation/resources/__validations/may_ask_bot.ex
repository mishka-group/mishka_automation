# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAskBot do
  @moduledoc """
  Whether something may reach the bot of a new `MishkaAutomation.BotItem`: it is a bot of the item's site, and
  not an archived one. What the bot may use for whoever wrote is asked at each call of its wake
  (`MishkaAutomation.Hooks.BotGuest`), so it never tells a person what they could not read.
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Changeset
  alias MishkaAutomation.Bot

  @impl true
  def validate(changeset, _opts, _context) do
    bot_id = Changeset.get_attribute(changeset, :bot_id)

    case Ash.get(Bot, bot_id, tenant: changeset.tenant, authorize?: false) do
      {:ok, %{archived_at: nil}} -> :ok
      {:ok, _archived} -> refused(gettext("This bot is archived. Restore it first."))
      {:error, _gone} -> refused(gettext("This bot is not here."))
    end
  end

  defp refused(sentence), do: {:error, field: :bot_id, message: sentence}
end
