# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.DecisionsPartsTest do
  @moduledoc "The Decisions page's own tabs keep the contract another extension's parts keep."
  use MishkaCmsCore.Test.PagePartsCase,
    plugin: MishkaAutomationWeb.Decisions.Parts,
    page: "automation.decisions",
    kind: :tab,
    own: true,
    record: %{waiting: 2, answered: 5, expired: 1}
end
