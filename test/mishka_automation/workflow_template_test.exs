# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.WorkflowTemplateTest do
  # `register!/2` rebuilds the global "automation:templates" event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Resources.Changes.FromTemplate

  @area "admin:dashboard:automation:workflow"

  setup do
    :ok = plug_in(:templates, MishkaAutomation.Test.Hooks.Templates)

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    editor = create_user_with_permissions!([@area], site_id: site.id)
    other_editor = create_user_with_permissions!([@area], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    alpha = create_project!(%{name: "Alpha"}, opts)
    testing = create_project!(%{name: "Testing"}, opts)

    for user <- [editor, other_editor], project <- [alpha, testing] do
      MishkaAutomation.add_member!(
        %{project_id: project.id, user_id: user.id, role: :editor},
        opts
      )
    end

    %{
      site: site,
      admin: admin,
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

  test "makes a draft at the level it may start at, with the template's steps and the answers in place",
       ctx do
    assert {:ok, workflow} =
             make(ctx, %{answers: %{"approver" => "role:publisher", "seconds" => "7"}})

    assert workflow.state == :draft
    assert workflow.level == 2
    assert workflow.name == "Ping a person"
    assert workflow.template_key == "test_ext.ping"
    refute workflow.template_try
    assert workflow.project_id == ctx.testing.id, "the project named like its group"

    [ask, pause] = workflow.draft["steps"]
    assert ask["settings"]["answered_by"] == ["role:publisher"]
    assert pause["settings"]["seconds"] == 7
    assert workflow.draft["limits"]["level"] == 2
    assert workflow.draft["metadata"]["template"] == "test_ext.ping"
    assert workflow.draft["metadata"]["template_name"] == "Ping a person"
    assert workflow.draft_problems == []
  end

  test "a name given wins over the template's, in the workflow and its draft", ctx do
    assert {:ok, workflow} = make(ctx, %{name: "  Ping the editors  "})
    assert workflow.name == "Ping the editors"
    assert workflow.draft["meta"]["name"] == "Ping the editors"

    assert {:ok, unnamed} = make(ctx, %{name: nil})
    assert unnamed.name == "Ping a person"
  end

  test "a blank name or one over the workflow name's limit is refused on the name", ctx do
    blank = "Give the workflow a name."

    for {name, said} <- [
          {"", blank},
          {"   ", blank},
          {String.duplicate("a", 121), "A name is 120 characters at most."}
        ] do
      assert {:error, error} = make(ctx, %{name: name})
      assert [%{field: :name} = refused] = error.errors
      assert unmarked(Exception.message(refused)) =~ said
    end

    assert {:ok, at_limit} = make(ctx, %{name: String.duplicate("a", 120)})
    assert String.length(at_limit.name) == 120
  end

  test "with no project named like its group it goes to General, two of one name told apart",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    projects = &FromTemplate.projects(ctx.site.id, %{group: &1}, ctx.admin)
    assert {_projects, first} = projects.("Shipping")
    assert first == ctx.alpha.id

    general = create_project!(%{name: "General"}, opts)
    assert {_projects, picked} = projects.("Shipping")
    assert picked == general.id
    assert {_projects, ^picked} = FromTemplate.projects(ctx.site.id, nil, ctx.admin)
    assert {_projects, named} = projects.("testing")
    assert named == ctx.testing.id

    twin_project!(general, opts)
    saved = %{group: "Shipping", project_id: ctx.testing.id}
    assert {all, of_its_own} = FromTemplate.projects(ctx.site.id, saved, ctx.admin)
    assert of_its_own == ctx.testing.id

    assert all |> Enum.map(&elem(&1, 0)) |> Enum.sort() ==
             ["Alpha", "General", "General (2)", "Testing"]
  end

  test "the project given wins, and the person needs to edit it", ctx do
    assert {:ok, workflow} = make(ctx, %{project_id: ctx.alpha.id})
    assert workflow.project_id == ctx.alpha.id

    assert {:error, %Ash.Error.Forbidden{}} = make(ctx, %{project_id: ctx.alpha.id}, ctx.viewer)
  end

  test "a person with no role to make a workflow is told who can give them one", ctx do
    assert {:error, error} = make(ctx, %{}, ctx.viewer)
    assert Exception.message(error) =~ "Someone who manages its projects can add you"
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
      start_run!(%{workflow_id: try.id, sandbox: true}, opts)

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
