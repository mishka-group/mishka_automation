# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Live.Admin.Dashboard.People.Helpers do
  @moduledoc """
  What People and one person follow. They read themselves again as
  `MishkaAutomationWeb.Live.Refresh` says, from what their changes move
  (`MishkaAutomationWeb.People.Heard`).
  """

  alias MishkaAutomation.Topics

  @doc "What People and one person follow for `site_id`: all their rows and numbers are read from."
  @spec topics(String.t()) :: [String.t()]
  def topics(site_id),
    do:
      Topics.workflows(site_id) ++
        Topics.runs(site_id) ++
        Topics.cards(site_id) ++
        Topics.projects(site_id) ++
        Topics.members(site_id) ++
        Topics.removals(site_id) ++
        Topics.people(site_id) ++ Topics.spend(site_id) ++ Topics.budgets(site_id)
end
