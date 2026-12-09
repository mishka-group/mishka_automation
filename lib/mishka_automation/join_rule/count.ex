# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.Count do
  @moduledoc """
  The core join rule `count`: the group is done when `needed` branches **succeeded** (the
  join's `count`, owner 2026-12-01); the branches still running are then skipped. When every
  branch ended first, it ends as succeeded and hands every entry on.
  """
  use MishkaAutomation.JoinRule,
    key: "count",
    label: "A number of them",
    summary: "Done once that many branches succeeded; the rest are skipped.",
    counted: true

  @impl true
  def met?(%{ok: ok, needed: needed}, _options), do: ok >= needed
end
