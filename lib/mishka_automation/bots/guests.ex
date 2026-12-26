# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Bots.Guests do
  @moduledoc """
  What a bot's wake for a guest of a chat may read (#59, #22): what a signed-out visitor of the site may, and nothing
  else. The run holds it (`MishkaAutomation.AI.StepType.Agent.Tools`), whatever the bot's instructions or the message
  say.

    * **A tool its extension opened to anyone** (`open_to: :anyone`) runs as nobody
      (`MishkaAutomation.Hub.Open`), so its own policy lets nobody in and its answer holds only its
      open fields.
    * **`knowledge.search`** reads the records the site published, through each record's own read as nobody
      (`MishkaAutomation.Knowledge.Reader`, `visitor: true`); never a note, a file or a page kept in
      Knowledge.
    * **Every other tool**, and every one that changes something, is neither offered nor run.

  The bot's own account must be allowed the tool too, so a guest never gets more than the bot has.
  """

  alias MishkaAutomation.BotItem
  alias MishkaAutomation.Hub.{Caller, Group, Open, Tool}

  require Ash.Query

  @search "knowledge.search"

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
  def may?(%{risk: :read, open_to: :anyone}), do: true
  def may?(%{name: @search}), do: true
  def may?(_tool), do: false

  @doc "Who calls `tool` in a wake that `caller` runs: nobody for a guest's open read, else the caller."
  @spec caller(Caller.t(), Tool.t()) :: Caller.t()
  def caller(%Caller{visitor: true, site_id: site_id}, %{open_to: :anyone, name: name}),
    do:
      Open.caller(site_id, %Group{
        key: "open",
        label: "open",
        access: :open,
        open_to: :anyone,
        holds: :picked,
        tools: [name],
        reads_only: true
      })

  def caller(caller, _tool), do: caller
end
