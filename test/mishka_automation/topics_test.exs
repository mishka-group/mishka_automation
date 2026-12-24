# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.TopicsTest do
  @moduledoc """
  The topics a page follows are the ones its resources publish, and every AI-only part is off
  until the AI stage turns it on.
  """
  # The feature test changes the app's env.
  use ExUnit.Case, async: false

  alias MishkaAutomation.Topics

  alias MishkaAutomation.Settings.Features

  test "a site's runs and workflows, and every site's for nil" do
    assert Topics.runs("s1") == ["automation:run:s1:created", "automation:run:s1:updated"]
    assert Topics.runs(nil) == ["automation:run:created", "automation:run:updated"]
    assert "automation:workflow:s1:destroyed" in Topics.workflows("s1")
  end

  test "a site's gallery follows its own saved and featured templates" do
    assert Topics.templates("s1") == ["automation:template:s1:changed"]
  end

  test "a site's level history, and every site's for nil" do
    assert Topics.level_changes("s1") == ["automation:level_change:s1:created"]
    assert Topics.level_changes(nil) == ["automation:level_change:created"]
  end

  test "one run's page follows the run, its step runs, its branches and its lines" do
    assert Topics.run("r1") == [
             "automation:run:r1",
             "automation:step_run:r1",
             "automation:branch:r1",
             "automation:run_event:r1"
           ]
  end

  test "a site's step runs, connections and step type switches, the live pages follow" do
    assert Topics.step_runs("s1") == [
             "automation:step_run:s1:created",
             "automation:step_run:s1:updated"
           ]

    assert Topics.step_runs(nil) == ["automation:step_run:created", "automation:step_run:updated"]
    assert "automation:connection:s1:created" in Topics.connections("s1")
    assert Topics.step_type_switches("s1") == ["automation:step_type_switch:s1:changed"]
    assert Topics.block_rules("s1") == ["automation:block_rule:s1:changed"]
  end

  test "the topics are the resources' own publish names" do
    for {resource, prefix} <- [
          {MishkaAutomation.Run, "automation:run"},
          {MishkaAutomation.StepRun, "automation:step_run"},
          {MishkaAutomation.Branch, "automation:branch"},
          {MishkaAutomation.RunEvent, "automation:run_event"},
          {MishkaAutomation.Wait, "automation:wait"},
          {MishkaAutomation.Workflow, "automation:workflow"},
          {MishkaAutomation.LevelChange, "automation:level_change"},
          {MishkaAutomation.SavedTemplate, "automation:template"},
          {MishkaAutomation.Connection, "automation:connection"},
          {MishkaAutomation.StepTypeSwitch, "automation:step_type_switch"},
          {MishkaAutomation.BlockRule, "automation:block_rule"}
        ] do
      assert Ash.Notifier.PubSub.Info.prefix(resource) == prefix
    end
  end

  test "Evals and Checks alone of the AI parts are on, and one turns on or off in one place" do
    assert Enum.filter(Features.all(), &Features.on?/1) == [:evals, :checks]

    Application.put_env(:mishka_automation, :features, spend: true, evals: false)
    on_exit(fn -> Application.delete_env(:mishka_automation, :features) end)

    assert Features.on?(:spend)
    refute Features.on?(:evals)
  end
end
