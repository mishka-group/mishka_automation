# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.ProjectsPartsTest do
  @moduledoc "The Projects page's own button and drawer card keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Plugins.ProjectsPage,
    page: "automation.projects",
    kind: :panel,
    own: true
end
