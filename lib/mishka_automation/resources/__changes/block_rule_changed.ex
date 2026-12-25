# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.BlockRuleChanged do
  @moduledoc """
  A rule of a site's "Never allowed" (`MishkaAutomation.BlockRule`) added or lifted: once it is
  committed, every node forgets the list it kept (`MishkaAutomation.Hub.Rules.Kept.forget/1`), so
  the next tool call and the next step of a run read the rules as they are now, a workflow whose
  starts waited for a tool it named goes on (`MishkaAutomation.Engine.Needs.changed/0`), and the eval suites
  whose work may call a tool it names are asked (`MishkaAutomation.Evals.AfterChange`).
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias MishkaAutomation.BlockRule
  alias MishkaAutomation.Engine.Needs
  alias MishkaAutomation.Evals.AfterChange
  alias MishkaAutomation.Hub.Rules.Kept

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.after_transaction(changeset, fn
      _changeset, {:ok, %{site_id: site_id, pattern: pattern}} = done ->
        :ok = Kept.forget({:never, site_id})
        :ok = Needs.changed()
        :ok = AfterChange.tool(site_id, &BlockRule.blocks?(pattern, &1))
        done

      _changeset, not_done ->
        not_done
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
