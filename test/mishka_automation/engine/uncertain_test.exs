# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.KilledStepTypes do
  @moduledoc false
  def call(%{types: types} = data),
    do: {:reply, %{data | types: types ++ [MishkaAutomation.Engine.UncertainTest.DiesOnce]}}
end

defmodule MishkaAutomation.Engine.UncertainTest do
  # `register!/2` rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaCmsCore.Test.Installer

  defmodule DiesOnce do
    @moduledoc false
    use MishkaAutomation.StepType,
      key: "test.dies_once",
      kind: :tool,
      effect: :outside,
      outcomes: ["ok"]

    @impl MishkaAutomation.StepType
    def label, do: "Dies once"

    @impl MishkaAutomation.StepType
    def summary, do: "Its process is killed on the first attempt."

    @impl Jido.Action
    def run(_params, %{key: key}) do
      counter = :persistent_term.get({__MODULE__, :calls})
      :counters.add(counter, 1, 1)
      send(:persistent_term.get({__MODULE__, :test}), {:called, key})

      case :counters.get(counter, 1) do
        1 -> Process.exit(self(), :kill)
        _ -> {:ok, %{outcome: "ok", output: %{"calls" => :counters.get(counter, 1)}}}
      end
    end
  end

  setup do
    :persistent_term.put({DiesOnce, :calls}, :counters.new(1, []))
    :persistent_term.put({DiesOnce, :test}, self())

    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.KilledStepTypes,
        MishkaAutomation.StepTypes.event()
      )

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    %{site: site, admin: admin, project: project}
  end

  test "a step whose process is killed ends uncertain, and its next attempt sends the same key",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    step = %{
      "id" => "risky",
      "group" => "main",
      "type" => "test.dies_once",
      "name" => "Risky",
      "retry" => %{"max_attempts" => 2, "backoff_seconds" => 1}
    }

    draft = %{
      "meta" => %{"name" => "Risky"},
      "trigger" => %{"type" => "manual"},
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [step]
    }

    workflow =
      MishkaAutomation.create_workflow!(%{project_id: ctx.project.id, draft: draft}, opts)

    workflow = MishkaAutomation.publish_workflow!(workflow, opts)
    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts)
    Oban.drain_queue(queue: :automation, with_recursion: true)

    assert_receive {:called, key}
    run = MishkaAutomation.get_run!(run.id, opts)
    assert run.state == :waiting

    [first] = MishkaAutomation.list_step_runs!(opts) |> Enum.filter(&(&1.run_id == run.id))
    assert first.state == :failed

    wait =
      MishkaAutomation.list_waits!(opts)
      |> Enum.find(&(&1.run_id == run.id and &1.state == :open))

    assert wait.purpose == :retry

    wait
    |> Ash.Changeset.for_update(:expire, %{},
      tenant: ctx.site.id,
      context: %{private: %{ash_oban?: true}},
      authorize?: false
    )
    |> Ash.update!()

    Oban.drain_queue(queue: :automation, with_recursion: true)

    assert_receive {:called, ^key}
    assert MishkaAutomation.get_run!(run.id, opts).state == :succeeded
  end
end
