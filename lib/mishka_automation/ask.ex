# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Ask do
  @moduledoc """
  "Ask a model in one call" (`MishkaAutomation.ask/1`, #45, #269) as the core knows it: whether a
  site can be asked, and who answers. The core has no AI of its own, so the AI part names the
  module that answers on the event `"automation:ask"` (`MishkaAutomation.Events.ask/0`), run in
  the site's pipeline: with its hook stopped, or its package switched off on the site, nobody
  answers and every question is `{:error, :not_available}`.

  An extension that shows an AI button asks `available?/2` first and says nothing about AI when it
  is false. `ask/1` answers the same for a site that is not available, so a call without the
  question is safe too:

      case MishkaAutomation.ask(%{site_id: site.id, actor: user, prompt: "Two words for hello."}) do
        {:ok, %{answer: text}} -> text
        {:error, :not_available} -> nil
        {:error, reason} -> show(reason)
      end

  The extension must check itself that the person may ask, before it calls: `ask/1` asks no
  Automation permission of them. What a question costs counts in the budget of the site's oldest
  project too, where its hidden draft lives.

  `MishkaAutomation.AI.Ask` says what a question holds and what its answers are.
  """

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Events
  alias MishkaAutomation.Settings.Switch

  @doc "Whether `site_id` can be asked now for `job`: Automation is on there, and so is its AI part."
  @spec available?(String.t() | nil, String.t()) :: boolean()
  def available?(site_id, job \\ "default") do
    case answers(site_id) do
      {:ok, module} -> module.available?(site_id, job)
      :error -> false
    end
  end

  @doc "Asks `request`, a map with atom keys, see `MishkaAutomation.ask/1`."
  @spec ask(map()) :: {:ok, map()} | {:error, term()}
  def ask(%{} = request) do
    case answers(request[:site_id]) do
      {:ok, module} -> module.ask(request)
      :error -> {:error, :not_available}
    end
  end

  defp answers(site_id) when is_binary(site_id) do
    with true <- Switch.on?(site_id),
         %{asks: module} when is_atom(module) and not is_nil(module) <-
           Hooks.call(Events.ask(), %{asks: nil, site_id: site_id}, site_id) do
      {:ok, module}
    else
      _nobody -> :error
    end
  end

  defp answers(_no_site), do: :error
end
