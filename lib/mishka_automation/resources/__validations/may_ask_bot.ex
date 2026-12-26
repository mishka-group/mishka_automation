# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Validations.MayAskBot do
  @moduledoc """
  Whether the person may write to the bot of a new `MishkaAutomation.BotItem`: it is a bot of the item's
  site, not an archived one, and it has no tool the person may not use themselves
  (`MishkaAutomation.Bots.Tools.beyond/2`). So a bot never tells a person what they could not read.

  With `tools: false` the tools are not asked about here: the wake of an item from a chat is given each
  tool as its writer may use it (`MishkaAutomation.Hooks.BotGuest`).
  """

  use Ash.Resource.Validation
  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Bot
  alias MishkaAutomation.Bots.Tools

  @impl true
  def validate(changeset, opts, context) do
    bot_id = Changeset.get_attribute(changeset, :bot_id)

    case Ash.get(Bot, bot_id, tenant: changeset.tenant, authorize?: false) do
      {:ok, %{archived_at: nil} = bot} -> tools(opts[:tools], bot, context.actor)
      {:ok, _archived} -> refused(gettext("This bot is archived. Restore it first."))
      {:error, _gone} -> refused(gettext("This bot is not here."))
    end
  end

  defp tools(false, _bot, _person), do: :ok
  defp tools(_asked, bot, person), do: bot.tools |> Tools.beyond(person) |> allowed()

  defp allowed([]), do: :ok

  defp allowed([tool | _more]),
    do:
      refused(
        plain(
          "default",
          gettext_noop(
            "This bot uses {$tool}, which you may not use yourself, so it cannot answer you."
          ),
          tool: tool
        )
      )

  defp refused(sentence), do: {:error, field: :bot_id, message: sentence}
end
