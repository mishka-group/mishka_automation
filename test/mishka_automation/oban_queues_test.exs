# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.ObanQueuesTest do
  @moduledoc """
  The engine's queues (`MishkaAutomation.Engine`, "Queues"): a run's steps on
  `automation_runs`, a group's branches on `automation_branches`, and everything that keeps time
  on `automation`, every scheduler job included, so a slow step never holds a slot a tick, an
  expiry or an alert needs. Knowledge captures, parses and cuts on its own, `knowledge_index`, and embeds
  and deletes a retired space's vectors on its own, `knowledge_embed`, so a large import or a
  change of model never slows a run; its eval suites run on `knowledge_eval`, and
  so does a prompt in shadow, which asks a model after a run (#339), and the lesson writer after a run or a coding task (#423). A source that
  captures by itself runs on `knowledge_capture` (#238), so a slow site to crawl never holds a
  slot of the index.
  """
  use ExUnit.Case, async: true

  @own %{
    {MishkaAutomation.Run, :advance} => :automation_runs,
    {MishkaAutomation.Branch, :advance} => :automation_branches,
    {MishkaAutomation.KnowledgeItem, :index} => :knowledge_index,
    {MishkaAutomation.KnowledgeCapture, :run} => :knowledge_index,
    {MishkaAutomation.KnowledgeSource, :run} => :knowledge_capture,
    {MishkaAutomation.KnowledgeMemory, :tidy} => :knowledge_capture,
    {MishkaAutomation.KnowledgeSpace, :embed} => :knowledge_embed,
    {MishkaAutomation.KnowledgeSpace, :purge} => :knowledge_embed,
    {MishkaAutomation.EvalSuite, :run} => :knowledge_eval,
    {MishkaAutomation.PromptShadow, :look} => :knowledge_eval,
    {MishkaAutomation.CodingTask, :teach} => :knowledge_eval,
    {MishkaAutomation.Run, :teach} => :knowledge_eval
  }

  defp triggers do
    for resource <- Ash.Domain.Info.resources(MishkaAutomation),
        AshOban in Spark.extensions(resource),
        trigger <- AshOban.Info.oban_triggers(resource),
        do: {resource, trigger}
  end

  defp scheduled_actions do
    for resource <- Ash.Domain.Info.resources(MishkaAutomation),
        AshOban in Spark.extensions(resource),
        schedule <- AshOban.Info.oban_scheduled_actions(resource),
        do: {resource, schedule}
  end

  test "a run's steps, a group's branches and Knowledge's index and embeddings have their own queue, and every other job is on automation" do
    for {resource, trigger} <- triggers() do
      assert trigger.queue == Map.get(@own, {resource, trigger.name}, :automation),
             "#{inspect(resource)} #{trigger.name} runs on #{trigger.queue}"
    end

    for {resource, schedule} <- scheduled_actions() do
      assert schedule.queue == :automation, "#{inspect(resource)} #{schedule.name}"
    end

    assert Map.keys(@own) -- Enum.map(triggers(), fn {r, t} -> {r, t.name} end) == []
  end

  test "every trigger's scheduler job runs on automation, the queue that keeps time" do
    for {resource, trigger} <- triggers() do
      assert trigger.scheduler_queue == :automation, "#{inspect(resource)} #{trigger.name}"
    end
  end

  test "the declared queues, the queues the jobs use and the queues a test drains agree" do
    declared = Keyword.keys(Application.fetch_env!(:mishka_automation, :oban_queues))

    used =
      Enum.map(triggers(), fn {_resource, trigger} -> trigger.queue end) ++
        Enum.map(scheduled_actions(), fn {_resource, schedule} -> schedule.queue end)

    # a run and a branch hop to the call lane, which no trigger starts in
    used = [MishkaAutomation.Engine.Lane.calls() | used]
    assert Enum.sort(Enum.uniq(used)) == Enum.sort(declared)
    assert MishkaAutomation.Test.Engine.queues() == declared

    assert declared == [
             :automation,
             :automation_runs,
             :automation_branches,
             :automation_calls,
             :knowledge_index,
             :knowledge_capture,
             :knowledge_embed,
             :knowledge_eval
           ]
  end
end
