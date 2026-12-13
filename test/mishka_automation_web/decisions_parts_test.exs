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

  import MishkaCmsCore.Test.Text
  import Phoenix.LiveViewTest, only: [render_component: 2]

  test "an answer by someone not named starts its sentence in capitals" do
    card = %{
      answer_kind: :approved,
      answered_by_id: "master",
      answered_by: %{name: "A master"},
      answered_at: DateTime.utc_now(),
      answer: nil
    }

    html =
      render_component(&MishkaAutomationWeb.Decisions.Parts.result_box/1,
        card: card,
        me: "site-admin"
      )

    assert unmarked(html) =~ "A master approved it just now"
  end
end
