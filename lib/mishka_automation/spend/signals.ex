# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Spend.Signals do
  @moduledoc """
  What the rows of spend tell each other, as Ash signals (hard rule 23):

    * `:spent`: a `MishkaAutomation.Usage` row was written for the first time (a call written
      again by its key emits nothing). `MishkaAutomation.UsageDay :add` adds it to its day's
      line, inline, in the usage's own transaction, so a day row always equals the sum of its
      usage rows.

  Another extension never listens here: it hears each usage row on
  `"automation:spend:recorded"` (`MishkaAutomation.Spend`).
  """

  use Ash.Signals

  signals do
    signal :spent do
      description "A model, Knowledge, tool or agent call was written once; its day's line adds it."
      argument :day, :date, allow_nil?: false

      argument :kind, :atom,
        allow_nil?: false,
        constraints: [one_of: [:model, :knowledge, :tool, :agent, :eval]]

      argument :workflow_id, :uuid
      argument :project_id, :uuid
      argument :person_id, :uuid
      argument :team_id, :uuid
      argument :provider, :string
      argument :provider_id, :uuid
      argument :model, :string
      argument :tokens_in, :integer, allow_nil?: false, default: 0
      argument :tokens_out, :integer, allow_nil?: false, default: 0
      argument :cache_read, :integer, allow_nil?: false, default: 0
      argument :cache_write, :integer, allow_nil?: false, default: 0
      argument :reasoning, :integer, allow_nil?: false, default: 0
      argument :cost, :decimal, allow_nil?: false, default: 0
      argument :unpriced_calls, :integer, allow_nil?: false, default: 0
    end
  end
end
