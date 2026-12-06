# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Factory do
  @moduledoc """
  Rows a test of Automation, or of an extension that plugs into it, starts from. It ships in `lib`
  for the same reason `MishkaCmsCore.Test.Factory` does: a dependency cannot reach into another
  project's `test/support`. The sites and users come from the core's factory; Automation's rows are
  made by `MishkaAutomation.Dev.Generator`, so each goes through its resource's create action.

    * `create_project!/1` and `create_workflow!/1`: one row, with the generator's defaults;
    * `live_workflow/2`: a site, its Automation admin, a project and a one-step workflow published
      with a trigger, so its trigger row exists;
    * `draft/1`: the draft that workflow is published from.
  """

  import MishkaCmsCore.Test.Factory, only: [create_site!: 0, create_user_with_permissions!: 2]

  alias MishkaAutomation.Dev.Generator

  @doc """
  A project, made through `MishkaAutomation.Project`'s `:create`. `opts` are its input and the
  call options `:actor`, `:tenant` and `:authorize?` (`MishkaAutomation.Dev.Generator.project/1`).
  """
  @spec create_project!(keyword()) :: Ash.Resource.Record.t()
  def create_project!(opts \\ []), do: opts |> Generator.project() |> Generator.generate()

  @doc """
  A workflow, made through `MishkaAutomation.Workflow`'s `:create`; `project_id` is given
  (`MishkaAutomation.Dev.Generator.workflow/1`).
  """
  @spec create_workflow!(keyword()) :: Ash.Resource.Record.t()
  def create_workflow!(opts \\ []), do: opts |> Generator.workflow() |> Generator.generate()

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
      [
        name: "Nightly check",
        project_id: project.id,
        draft: draft(trigger),
        actor: admin,
        tenant: site.id
      ]
      |> create_workflow!()
      |> MishkaAutomation.publish_workflow!(actor: admin, tenant: site.id)

    %{site: site, admin: admin, project: project, workflow: workflow}
  end

  @doc "A draft of one delay step started by `trigger`."
  @spec draft(map()) :: map()
  def draft(trigger) do
    %{
      "meta" => %{"name" => "Nightly check"},
      "trigger" => trigger,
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
