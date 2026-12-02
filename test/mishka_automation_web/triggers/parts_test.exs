# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.TabPartTest do
  @moduledoc "The Triggers tab keeps the page parts contract of One workflow."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomationWeb.Triggers.Parts,
    page: "automation.workflow",
    kind: :tab,
    own: true
end

defmodule MishkaAutomationWeb.Triggers.SectionPartTest do
  @moduledoc "The Triggers part keeps the page parts contract of Settings."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomationWeb.Triggers.Parts,
    page: "automation.settings",
    kind: :section,
    own: true
end
