# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowTemplateTest do
  # `register!/2` rebuilds the global "automation:templates" event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaCmsCore.Test.Installer

  @area "admin:dashboard:automation:workflow"

  setup do
    :ok = Installer.register!(MishkaAutomation.Test.Plugins.Templates, "automation:templates")

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    editor = create_user_with_permissions!([@area], site_id: site.id)
    other_editor = create_user_with_permissions!([@area], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    alpha = MishkaAutomation.create_project!(%{name: "Alpha"}, opts)
    testing = MishkaAutomation.create_project!(%{name: "Testing"}, opts)

    for user <- [editor, other_editor], project <- [alpha, testing] do
      MishkaAutomation.add_member!(
        %{project_id: project.id, user_id: user.id, role: :editor},
        opts
      )
    end

    %{
      site: site,
      editor: editor,
      other_editor: other_editor,
      alpha: alpha,
      testing: testing,
      viewer: create_user_with_permissions!([@area], site_id: site.id)
    }
  end

  defp make(ctx, params, actor \\ nil) do
    {template, params} = Map.pop(params, :template, "test_ext.ping")

    MishkaAutomation.create_from_template(template, params,
      actor: actor || ctx.editor,
      tenant: ctx.site.id
    )
  end

  test "makes a draft at level 1 with the template's steps and the answers in place", ctx do
    assert {:ok, workflow} =
             make(ctx, %{answers: %{"approver" => "role:publisher", "seconds" => "7"}})

    assert workflow.state == :draft
    assert workflow.level == 1
    assert workflow.name == "Ping a person"
    assert workflow.template_key == "test_ext.ping"
    refute workflow.template_try
    assert workflow.project_id == ctx.testing.id, "the project named like its group"

    [ask, pause] = workflow.draft["steps"]
    assert ask["settings"]["answered_by"] == ["role:publisher"]
    assert pause["settings"]["seconds"] == 7
    assert workflow.draft["limits"]["level"] == 1
    assert workflow.draft["metadata"]["template"] == "test_ext.ping"
    assert workflow.draft_problems == []
  end

  test "the project given wins, and the person needs to edit it", ctx do
    assert {:ok, workflow} = make(ctx, %{project_id: ctx.alpha.id})
    assert workflow.project_id == ctx.alpha.id

    assert {:error, %Ash.Error.Forbidden{}} = make(ctx, %{project_id: ctx.alpha.id}, ctx.viewer)
  end

  test "a person with no project to edit is told to make one", ctx do
    assert {:error, error} = make(ctx, %{}, ctx.viewer)
    assert Exception.message(error) =~ "Make a project first"
  end

  test "an answer its questions refuse and a template nobody has are refused", ctx do
    assert {:error, error} = make(ctx, %{answers: %{"approver" => "everyone"}})
    assert %{field: :answers} = hd(error.errors)

    assert {:error, error} = make(ctx, %{template: "nope.nothing"})
    assert Exception.message(error) =~ "There is no such template."
  end

  test "a try is kept by its maker, and dropped with its runs only while it is a try", ctx do
    assert {:ok, try} = make(ctx, %{try: true})
    assert try.template_try
    opts = [actor: ctx.editor, tenant: ctx.site.id]

    run =
      MishkaAutomation.start_run!(%{workflow_id: try.id, sandbox: true}, opts)

    assert {:error, %Ash.Error.Forbidden{}} =
             MishkaAutomation.drop_template_try(try, actor: ctx.other_editor, tenant: ctx.site.id)

    assert :ok = MishkaAutomation.drop_template_try(try, opts)
    assert {:error, _gone} = MishkaAutomation.get_run(run.id, opts)

    assert {:ok, other} = make(ctx, %{try: true})
    assert {:ok, kept} = MishkaAutomation.keep_template(other, opts)
    refute kept.template_try
    assert {:error, _refused} = MishkaAutomation.drop_template_try(kept, opts)
  end
end
