# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Templates.Core do
  @moduledoc """
  The templates Automation ships itself (`MishkaAutomation.Template`), listed before every
  extension's. None needs a model: each is built only from today's step types, so the gallery is
  never empty and each is a real, tested workflow.

    * `MishkaAutomation.Templates.WatchSite`: a schedule, a health check, and a person asked
      when the site is not well;
    * `MishkaAutomation.Templates.CallAfterApproval`: by hand, one approval, then an HTTP call
      through the site's connection "The service";
    * `MishkaAutomation.Templates.CheckAddresses`: by hand, a health check for each address of a
      list, gathered in one list.
  """

  @doc "The core's template modules, in the gallery's order."
  @spec templates() :: [module()]
  def templates,
    do: [
      MishkaAutomation.Templates.WatchSite,
      MishkaAutomation.Templates.CallAfterApproval,
      MishkaAutomation.Templates.CheckAddresses
    ]
end
