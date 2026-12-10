# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.Count do
  @moduledoc """
  The core join rule `count`: the group is done when `needed` branches **succeeded** (the
  join's `count`, owner 2026-12-01); the branches still running are then skipped. A branch a
  person refused (a rejected or ended card, `refused`) finished but did not succeed, so it never
  counts (`MishkaAutomation.JoinRule.approved/1`). When every branch ended first, it ends as
  succeeded and hands every entry on, the refused ones too; the join's output says how many were
  refused. To fail the group once too many were refused, use `approvals` ("Enough approvals").
  """
  use MishkaAutomation.JoinRule,
    key: "count",
    label: "A number of them",
    summary: "Done once that many branches succeeded; the rest are skipped.",
    counted: true

  alias MishkaAutomation.JoinRule

  @impl true
  def met?(counts, _options), do: JoinRule.approved(counts) >= counts.needed
end
