# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Dev.DesignSamplesTest do
  @moduledoc """
  The samples at the design's scale read on the Overview as the design's board counts them. It
  makes 1,040 workflows and a day of runs, minutes of work, so it is excluded by default; run it
  alone:

      mix test test/mishka_automation/dev_design_samples_test.exs --include scale
  """
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias MishkaAutomation.Dev.{DesignSamples, Samples}
  alias MishkaAutomationWeb.Overview.Page
  alias MishkaCmsCore.Dev.Seeds

  @moduletag :scale
  @moduletag timeout: :infinity

  # One day of runs is enough for today's numbers; the seed runs once for the module, and the
  # tests read the Overview as Alex Brandt, the site's owner, reads it.
  setup_all do
    context = module_sandbox()
    master = create_user_with_permissions!(["admin:dashboard:*"])

    {seeded, _log} =
      with_log(fn ->
        site = create_site!()
        made = Samples.seed(site.id, master, scale: :design, days: 1)
        [alex] = Seeds.seed_role_accounts(site.id, [{"alex.brandt", Samples.areas()}])
        %{site: site, made: made, master: master, page: Page.read(alex)}
      end)

    Map.merge(context, seeded)
  end

  test "the floor holds the board's workflows, by state, level and project", %{page: page} do
    board = DesignSamples.board()

    assert length(page.floor) == board.workflows
    assert Page.state_counts(page.floor) == Map.new(board.states)
    assert Page.level_counts(page.floor) == Map.new(board.levels)
    assert Enum.frequencies_by(page.floor, & &1.project) == Map.new(board.projects)
  end

  test "today's runs, their failures and the requests to go up are the board's", %{page: page} do
    board = DesignSamples.board()

    assert page.runs.total == board.today.runs
    assert page.runs.failed == board.today.failed
    assert page.runs.failed_workflows == board.today.failed_workflows
    assert page.runs.asked == board.today.asked
    assert Float.round(page.runs.well / page.runs.total * 100, 1) == 98.9
    assert page.trust.asks == board.asks
  end

  test "a second seed adds nothing", ctx do
    assert Samples.seed(ctx.site.id, ctx.master, scale: :design, days: 1).workflows == []
  end
end
