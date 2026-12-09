# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.All do
  @moduledoc """
  The core join rule `all` (the default): the group is done when every branch has finished.

  A branch a person refused (a rejected or ended card with no pipe for that answer) has finished
  too: it ends only itself, and the group goes on once the others finished, with the refusal in
  the join's output (`refused`). A failed branch is for the group's failure rule
  (`MishkaAutomation.FailureRule`): "fail" closes the group as failed at once, carrying on lets it
  finish. To let a refusal fail the group, use `approvals` ("Enough approvals").
  """
  use MishkaAutomation.JoinRule,
    key: "all",
    label: "Every branch",
    summary: "Waits for every branch."

  @impl true
  def met?(%{ok: ok, total: total}, _options), do: ok >= total
end
