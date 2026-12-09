# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.Approvals do
  @moduledoc """
  The core join rule `approvals`: the group is done when `needed` branches went through **and no
  person refused them** (a rejected or ended card counts against it, `refused`). Once that many
  approved, the branches still open are skipped. Once too many were refused for the rest to make
  up the number, the group fails at once, so its failure path (a pipe on "error") runs; the open
  cards close.

  Five approval steps in a together group, one per team, with "How many" 3: three approvals go
  on, three rejections fail the group.
  """
  use MishkaAutomation.JoinRule,
    key: "approvals",
    label: "Enough approvals",
    summary:
      "Done once that many branches were approved; fails as soon as that can no longer happen.",
    counted: true

  @impl true
  def met?(counts, _options), do: approved(counts) >= counts.needed

  @impl true
  def lost?(counts, _options), do: approved(counts) + counts.open < counts.needed

  @impl true
  def unmet(_counts, _options), do: :failed

  defp approved(%{ok: ok} = counts), do: ok - Map.get(counts, :refused, 0)
end
