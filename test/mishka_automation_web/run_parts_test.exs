# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.RunPartsTest do
  @moduledoc "One run's own record tabs keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Plugins.RunPage,
    page: "automation.run",
    kind: :tab,
    own: true
end

defmodule MishkaAutomationWeb.RunsHeaderPartsTest do
  @moduledoc "The Runs page's own head buttons keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomation.Plugins.RunsPage,
    page: "automation.runs",
    kind: :header_action,
    own: true
end
