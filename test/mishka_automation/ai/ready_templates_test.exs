# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.ReadyTemplatesTest do
  @moduledoc """
  What every template that asks a model promises before a key is there (#34): made with the answers
  it starts with it has no problem, its "Try it" ends well on a site with no model provider, and its
  card says what a run costs. What each does for real is in the scenarios (`content_templates_test`,
  `outside_templates_test`, `url_to_draft_test`).
  """
  # The stand-ins of the extensions are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Ready, only: [connection!: 2]

  alias MishkaAutomation.AI.Hooks.Templates
  alias MishkaAutomation.{Plugins, Run, Template}
  alias MishkaAutomation.Test.{BlogDesk, DocumentDesk}
  alias MishkaAutomation.Workflow.Draft

  setup do
    BlogDesk.install!()
    DocumentDesk.install!()
    site = create_site!()

    admin =
      create_user_with_permissions!(
        ["admin:dashboard:automation:*", "admin:dashboard:blog:post"],
        site_id: site.id
      )

    ctx = %{site: site, admin: admin, project: create_project!(actor: admin, tenant: site.id)}
    for name <- ["GitHub", "The help desk"], do: connection!(ctx, name)
    ctx
  end

  defp made!(ctx, actor, module) do
    MishkaAutomation.create_from_template!(
      Plugins.key(module),
      %{project_id: ctx.project.id, try: true},
      actor: actor,
      tenant: ctx.site.id
    )
  end

  test "each is made with no problem, by a site admin and by a master", ctx do
    for module <- Templates.templates(),
        actor <- [ctx.admin, create_user_with_permissions!(["admin:dashboard:*"])] do
      workflow = made!(ctx, actor, module)
      assert {module, workflow.draft_problems} == {module, []}

      ids =
        for(start <- Draft.starts(workflow.draft), start.key, do: start.key) ++
          Enum.map(workflow.draft["steps"], & &1["id"])

      assert {module, for(%{"key" => key} <- workflow.draft["groups"], key in ids, do: key)} ==
               {module, []}
    end
  end

  test "each says its cost, and its try ends well with no model provider", ctx do
    for module <- Templates.templates() do
      key = Plugins.key(module)
      {:ok, entry} = Template.fetch(key, %{site_id: ctx.site.id, actor: ctx.admin})
      assert entry.usual_cost =~ "model call"

      input =
        if function_exported?(module, :sample_input, 0), do: module.sample_input(), else: %{}

      run =
        start_run!(
          %{workflow_id: made!(ctx, ctx.admin, module).id, sandbox: true, input: input},
          opts(ctx)
        )

      drain()
      run = Ash.get!(Run, run.id, opts(ctx))
      assert {key, run.state, run.error} == {key, :succeeded, nil}

      # The two that start at a web page are given a sample of one, so they get to their end.
      last = %{"url_to_draft" => "post", "save_article" => "keep"}[key]
      if last, do: assert(is_binary(get_in(run.data, ["steps", last, "outcome"])), key)
    end
  end
end
