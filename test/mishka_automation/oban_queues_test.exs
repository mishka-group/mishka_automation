# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ObanQueuesTest do
  use ExUnit.Case, async: true

  test "every AshOban trigger runs on a queue the extension declares for the CMS" do
    declared = Keyword.keys(Application.fetch_env!(:mishka_automation, :oban_queues))

    used =
      for resource <- Ash.Domain.Info.resources(MishkaAutomation),
          AshOban in Spark.extensions(resource),
          trigger <- AshOban.Info.oban_triggers(resource),
          uniq: true,
          do: trigger.queue

    assert used != []
    assert used -- declared == []
  end
end
