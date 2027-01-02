# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.AnsweredByTest do
  @moduledoc """
  The small line under an AI's answer: what it says for what is known, and what it leaves out.
  """
  # The settings' cache is every test's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Test.Text
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomationWeb.AnsweredBy

  @haiku %{"id" => "claude-haiku-5-5", "name" => "Claude Haiku 5.5", "provider" => "anthropic"}
  @sonnet %{"id" => "claude-sonnet-5", "name" => "Claude Sonnet 5", "provider" => "anthropic"}

  setup do
    ctx = live_workflow()
    site_zone!(ctx, "Asia/Tokyo")
    ctx
  end

  defp line(ctx, attrs) do
    html =
      render_component(
        &AnsweredBy.line/1,
        Map.merge(%{id: "one", site_id: ctx.site.id, by: %{}}, Map.new(attrs))
      )

    LazyHTML.from_fragment(html)
  end

  defp said(line, part) do
    line
    |> LazyHTML.query("[data-testid=answered-by#{part}]")
    |> LazyHTML.text()
    |> unmarked()
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  test "says the model by its name, the time, the cost and how long it worked", ctx do
    by = %{
      "models" => [@haiku],
      "job" => "default",
      "tokens_in" => 12_400,
      "tokens_out" => 310,
      "calls" => 3,
      "tools" => 1,
      "unpriced" => 0,
      "ms" => 6_200
    }

    line = line(ctx, by: by, at: DateTime.utc_now(), cost: Decimal.new("0.002"))

    assert said(line, "-model") == "Claude Haiku 5.5"
    assert said(line, "-time") =~ ~r/^\d\d:\d\d$/
    assert said(line, "-cost") == "$0.002"
    assert said(line, "-took") == "6s"

    details = said(line, "-details")
    assert details =~ "Claude Haiku 5.5 (claude-haiku-5-5), anthropic"
    assert details =~ "12,400 in · 310 out"
    assert details =~ "3 calls to a model"
    assert details =~ "1 use of a tool"
  end

  test "an older day stands with its date, on the clock of the site", ctx do
    # The evening of the 2nd in UTC is the morning of the 3rd in Tokyo.
    line = line(ctx, at: ~U[2026-10-02 22:15:00.000000Z])

    assert said(line, "-time") == "Oct 3 at 07:15"
    assert said(line, "-details") =~ "Oct 3, 2026, 07:15"
  end

  test "the last of two models is named, and the other one counted", ctx do
    line = line(ctx, by: %{"models" => [@sonnet, @haiku]}, at: DateTime.utc_now())

    assert said(line, "-model") == "Claude Haiku 5.5"
    assert said(line, "-more") == "+1"
    assert said(line, "-details") =~ "claude-sonnet-5"
  end

  test "a cost under a cent is no zero, and one with a call of no price says so", ctx do
    assert ctx |> line(cost: Decimal.new("0.0004")) |> said("-cost") == "<$0.001"

    by = %{"unpriced" => 1}
    assert ctx |> line(by: by, cost: Decimal.new("0.03")) |> said("-cost") == "$0.030+"
    assert ctx |> line(by: by, cost: Decimal.new(0)) |> said("-cost") == "no price"
  end

  test "what is not known is left out, and with nothing there is no line", ctx do
    line = line(ctx, at: DateTime.utc_now(), cost: Decimal.new(0))

    assert said(line, "-model") == ""
    assert said(line, "-cost") == ""
    refute said(line, "-details") =~ "Model"
    assert line(ctx, []) |> LazyHTML.to_html() |> String.trim() == ""
  end
end
