# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.RefusedBeforeAskingTest do
  @moduledoc """
  What can be known to fail is refused before a person is asked: the action's own changes say what
  they refuse once they run (`MishkaAutomation.Resources.Changes.Helpers.foreseen/2`), and the hub
  asks them before it opens a card. The same call that can run still asks.
  """
  # The site's choices of tools are the node's settings cache.
  use MishkaAutomation.Test.Case, async: false
  use MishkaAutomation.Test.HubToolCase

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.Hub.{DryRun, Error, Tool}
  alias MishkaAutomation.{Run, Tools, Wait, Workflow}
  alias MishkaAutomation.Settings.StandIns

  @moduletag :capture_log
  @start "automation:run:start"

  setup do
    people = people!(["admin:dashboard:automation:*"])
    opts = [actor: people.admin, tenant: people.site.id]
    project = create_project!([name: "Shop"] ++ opts)
    draft = trigger_draft(%{"type" => "manual"})

    Map.merge(people, %{
      never: create_workflow!([name: "Never live", project_id: project.id, draft: draft] ++ opts),
      live: published_workflow!([name: "Live", project_id: project.id, draft: draft] ++ opts),
      hubs:
        for who <- [people.admin, people.master] do
          caller(who, people.site.id, group: "all", read_only: false)
        end
    })
  end

  defp cards(ctx), do: Wait |> Ash.read!(authorize?: false, tenant: ctx.site.id) |> length()

  defp refused!(hub, tool, args) do
    assert {:refused, _why} = refused = call_tool(hub, tool, args)
    refused |> Error.of() |> Error.sentence_of() |> unmarked()
  end

  defp ask!(ctx, name),
    do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(name), :ask)

  test "a real run of a workflow that was never published", ctx do
    ask!(ctx, @start)

    for hub <- ctx.hubs do
      args = %{"input" => %{"workflow_id" => ctx.never.id, "sandbox" => false}}
      assert refused!(hub, @start, args) =~ "until it is published"
    end

    assert cards(ctx) == 0
    assert Ash.read!(Run, authorize?: false, tenant: ctx.site.id) == []

    [hub | _master] = ctx.hubs
    args = %{"input" => %{"workflow_id" => ctx.live.id, "sandbox" => false}}
    assert {:asked, _card} = call_tool(hub, @start, args)
    assert cards(ctx) == 1
    # Asking wrote nothing.
    assert Ash.read!(Run, authorize?: false, tenant: ctx.site.id) == []
  end

  test "a stop of a run that has ended, a publish of a draft that cannot run", ctx do
    run = start_run!(%{workflow_id: ctx.live.id}, actor: ctx.admin, tenant: ctx.site.id)
    ended = Ash.Seed.update!(run, %{state: :succeeded, finished_at: DateTime.utc_now()})
    broken = Ash.Seed.update!(ctx.never, %{draft: %{"trigger" => %{}, "steps" => [%{}]}})

    for actor <- [ctx.admin, ctx.master],
        opts = [actor: actor, tenant: ctx.site.id, context: %{shared: %{}}],
        {resource, action, record} <- [{Run, :cancel, ended}, {Workflow, :publish, broken}] do
      # No agent is offered these: whatever tool runs them, its call is checked the same.
      name = "automation:#{action}"
      tool = %Tool{name: name, resource: resource, action: action}
      assert {:invalid, sentence} = DryRun.check(tool, %{"id" => record.id}, opts)
      assert sentence != ""
    end

    assert Ash.get!(Workflow, broken.id, tenant: ctx.site.id, authorize?: false).live_version_id ==
             nil
  end

  test "the actions refuse the same calls themselves", ctx do
    assert {:error, error} =
             Run
             |> Ash.Changeset.for_create(:start, %{workflow_id: ctx.never.id, sandbox: false},
               actor: ctx.admin,
               tenant: ctx.site.id
             )
             |> Ash.create()

    assert Exception.message(error) =~ "until it is published"

    assert %{live_version_id: nil} =
             Ash.get!(Workflow, ctx.never.id, tenant: ctx.site.id, authorize?: false)
  end
end
