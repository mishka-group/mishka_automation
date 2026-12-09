# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Factory do
  @moduledoc """
  Rows a test of Automation, or of an extension that plugs into it, starts from. It ships in `lib`
  for the same reason `MishkaCmsCore.Test.Factory` does: a dependency cannot reach into another
  project's `test/support`. The sites and users come from the core's factory; Automation's rows are
  made by `MishkaAutomation.Dev.Generator`, so each goes through its resource's create action with
  every argument named.

    * `create_project!/2`, `create_workflow!/2` and `start_run!/2`: one row;
    * `published_workflow!/2`: a workflow made and published, so its version runs;
    * `live_workflow/2`: a site, its Automation admin, a project and a one-step workflow published
      with a trigger, so its trigger row exists;
    * `trigger_draft/1`: the draft that workflow is published from.

  Each row function takes its input and the call options apart, as the domain's code interface
  does, or both in one keyword list:

      create_workflow!(%{project_id: project.id, draft: draft}, actor: admin, tenant: site.id)
      create_workflow!(project_id: project.id, draft: draft, actor: admin, tenant: site.id)

  A row made with an `:actor` is made as that person makes it, their permissions checked; one with
  none is made as a seed makes it, unchecked. `authorize?: false` skips the check for an actor.
  """

  import MishkaCmsCore.Test.Factory, only: [create_site!: 0, create_user_with_permissions!: 2]

  alias MishkaAutomation.Dev.Generator

  @doc """
  A project, made through `MishkaAutomation.Project`'s `:create`; its actor is its first publisher
  (`MishkaAutomation.Dev.Generator.project/1`).
  """
  @spec create_project!(map() | keyword(), keyword()) :: Ash.Resource.Record.t()
  def create_project!(input \\ [], opts \\ []) do
    input
    |> call(opts)
    |> Generator.project()
    |> Generator.generate()
  end

  @doc """
  A workflow, made through `MishkaAutomation.Workflow`'s `:create`; `project_id` is given
  (`MishkaAutomation.Dev.Generator.workflow/1`). With a `draft` and no `name`, it is named by its
  draft (`meta.name`), as the action names it.
  """
  @spec create_workflow!(map() | keyword(), keyword()) :: Ash.Resource.Record.t()
  def create_workflow!(input \\ [], opts \\ []) do
    input
    |> call(opts)
    |> named_by_draft()
    |> Generator.workflow()
    |> Generator.generate()
  end

  defp named_by_draft(opts) do
    case Keyword.has_key?(opts, :draft) and not Keyword.has_key?(opts, :name) do
      true -> Keyword.put(opts, :name, nil)
      false -> opts
    end
  end

  @doc """
  A workflow made (`create_workflow!/2`) and published (`MishkaAutomation.Workflow`'s `:publish`)
  by the same actor on the same site, so a run starts on its version.
  """
  @spec published_workflow!(map() | keyword(), keyword()) :: Ash.Resource.Record.t()
  def published_workflow!(input, opts \\ []) do
    all = call(input, opts)
    workflow = create_workflow!(all)

    MishkaAutomation.publish_workflow!(
      workflow,
      Keyword.take(all, [:actor, :tenant, :authorize?])
    )
  end

  @doc """
  `workflow` standing at `level` (1 to 4), written as a seed: a new workflow is made at level 2
  at most and earns the rest (`MishkaAutomation.Resources.Fragments.WorkflowTrust`), so a test of a
  step that reaches outside, which waits for a person at level 2
  (`MishkaAutomation.Trust.Gate`), puts its workflow at level 4 to see the step run alone. Call it
  after publishing: a publish sets the level its draft says.
  """
  @spec at_level!(Ash.Resource.Record.t(), 1..4) :: Ash.Resource.Record.t()
  def at_level!(workflow, level) when level in 1..4,
    do: Ash.Seed.update!(workflow, %{level: level})

  @doc """
  A run, started through `MishkaAutomation.Run`'s `:start`; `workflow_id` is given
  (`MishkaAutomation.Dev.Generator.run/1`). Its first job is queued: `drain/1` of
  `MishkaAutomation.Test.Engine` runs it.
  """
  @spec start_run!(map() | keyword(), keyword()) :: Ash.Resource.Record.t()
  def start_run!(input, opts \\ []) do
    input
    |> call(opts)
    |> Generator.run()
    |> Generator.generate()
  end

  defp call(input, opts) do
    all = Keyword.merge(Enum.to_list(input), opts)
    Keyword.put_new(all, :authorize?, Keyword.has_key?(all, :actor))
  end

  @doc "A site, its Automation admin, a project and a published workflow started by `trigger`."
  @spec live_workflow(map(), keyword()) :: map()
  def live_workflow(trigger \\ %{"type" => "manual"}, opts \\ []) do
    site = Keyword.get_lazy(opts, :site, &create_site!/0)

    admin =
      Keyword.get_lazy(opts, :admin, fn ->
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      end)

    project = create_project!(name: "Triggers", actor: admin, tenant: site.id)

    workflow =
      published_workflow!(
        name: "Nightly check",
        project_id: project.id,
        draft: trigger_draft(trigger),
        actor: admin,
        tenant: site.id
      )

    %{site: site, admin: admin, project: project, workflow: workflow}
  end

  @doc "A draft of one delay step started by `trigger`."
  @spec trigger_draft(map()) :: map()
  def trigger_draft(trigger) do
    %{
      "meta" => %{"name" => "Nightly check"},
      "triggers" => [trigger],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => "g",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 60}
        }
      ]
    }
  end
end
