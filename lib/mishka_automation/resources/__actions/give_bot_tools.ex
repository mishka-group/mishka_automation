# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Actions.GiveBotTools do
  @moduledoc """
  The save of `MishkaAutomation.Bots.Page.ToolGiveForm`: each picked tool is given to the bot as the person on
  the page (`MishkaAutomation.BotTool`, `:give`), all of them or none.
  """

  use Ash.Resource.ManualCreate
  use Gettext, backend: MishkaCmsCore.Gettext

  alias Ash.Error.Changes.InvalidAttribute
  alias MishkaAutomation.{Bot, BotTool, Scope}
  alias MishkaAutomation.Bots.Page
  alias MishkaAutomation.Decisions.CardForm

  @impl true
  def create(%{attributes: given, resource: form}, _opts, %{actor: %{} = person}) do
    with [_one | _more] = names <- Enum.uniq(given.tools),
         %Bot{} = bot <- Page.bot(person, given.bot_id),
         {:ok, _tools} <- all(names, bot, given, person) do
      {:ok, struct(form, Map.put(given, :id, Ash.UUID.generate()))}
    else
      [] -> {:error, refusal(:tools, gettext("Pick at least one tool."))}
      nil -> {:error, refusal(:base, gettext("It is not here any more."))}
      {:error, error} -> {:error, CardForm.refused(error, form)}
    end
  end

  def create(_changeset, _opts, _context), do: {:error, Ash.Error.Forbidden.exception([])}

  defp all(names, bot, given, person) do
    Ash.transact(BotTool, fn ->
      Enum.reduce_while(names, {:ok, []}, &one(&1, &2, bot, given, person))
    end)
  end

  defp one(name, {:ok, done}, bot, given, person) do
    params = %{bot_id: bot.id, name: name, policy: given.policy, why: given[:why]}

    case Scope.create(BotTool, :give, params, person, bot.site_id) do
      {:ok, tool} -> {:cont, {:ok, [tool | done]}}
      {:error, error} -> {:halt, {:error, error}}
    end
  end

  defp refusal(field, sentence), do: InvalidAttribute.exception(field: field, message: sentence)
end
