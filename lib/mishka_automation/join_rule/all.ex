# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRule.All do
  @moduledoc "The core join rule `all` (the default): the group is done when every branch succeeded."
  use MishkaAutomation.JoinRule,
    key: "all",
    label: "Every branch",
    summary: "Waits for every branch."

  @impl true
  def met?(%{ok: ok, total: total}, _options), do: ok >= total
end
