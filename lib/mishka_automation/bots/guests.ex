# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Guests do
  @moduledoc """
  What a bot's wake for a guest of a chat may read (#59, #22): what a signed-out visitor of the site may, and nothing
  else. The run holds it (`MishkaAutomation.AI.StepType.Agent.Tools`), whatever the bot's instructions or the message
  say.

    * **What a visitor reads** (`MishkaAutomation.Guard.Visitor.reads?/1`): a tool its extension opened to anyone, run as
      nobody, and `knowledge.search` over the records the site published.
    * **Every other tool**, and every one that changes something, is neither offered nor run.

  The bot's own account must be allowed the tool too, so a guest never gets more than the bot has.
  """

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Guard.Visitor
  alias MishkaAutomation.Hub.Tool

  require Ash.Query

  @doc "Whether the run `run_id` of `site_id` is a bot's wake for a guest. One query, by the index on the run."
  @spec run?(String.t() | nil, String.t() | nil) :: boolean()
  def run?(run_id, site_id) when is_binary(run_id) and is_binary(site_id) do
    BotItem
    |> Ash.Query.for_read(:of_run, %{run_id: run_id}, tenant: site_id, authorize?: false)
    |> Ash.Query.filter(not is_nil(guest) and is_nil(from_id))
    |> Ash.exists?()
  end

  def run?(_run_id, _site_id), do: false

  @doc "Whether a guest may be read with `tool`."
  @spec may?(Tool.t()) :: boolean()
  def may?(tool), do: Visitor.reads?(tool)
end
