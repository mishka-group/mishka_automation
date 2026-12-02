# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Triggers do
  @moduledoc """
  The site, admin, project and live workflow the triggers' tests start from: a one-step workflow
  (a delay) published with `trigger`, so its builder row exists.
  """

  import MishkaCmsCore.Test.Factory

  @doc "A site, its Automation admin, a project and a published workflow started by `trigger`."
  @spec live_workflow(map(), keyword()) :: map()
  def live_workflow(trigger \\ %{"type" => "manual"}, opts \\ []) do
    site = Keyword.get_lazy(opts, :site, &create_site!/0)

    admin =
      Keyword.get_lazy(opts, :admin, fn ->
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
      end)

    project = MishkaAutomation.create_project!(%{name: "Triggers"}, actor: admin, tenant: site.id)

    workflow =
      %{project_id: project.id, draft: draft(trigger)}
      |> MishkaAutomation.create_workflow!(actor: admin, tenant: site.id)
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
