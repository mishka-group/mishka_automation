# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.SavedTemplateManageTest do
  @moduledoc """
  Changing a saved template (#110): rename it, copy its workflow's draft again (secrets dropped),
  remove it. The maker, a person holding all of Automation on its site and a master may; a person
  of another site, or a teammate who is neither, is refused by the policies. Each change is
  announced on telemetry, and a card says whether its person may change it and whether its source
  workflow can be read.
  """
  use MishkaAutomation.Test.Case, async: true

  alias MishkaAutomation.Template

  @area "admin:dashboard:automation:workflow"

  @draft %{
    "meta" => %{"name" => "Call home"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [%{"key" => "main", "name" => "Main"}],
    "steps" => [
      %{
        "id" => "call",
        "group" => "main",
        "type" => "http",
        "name" => "Call",
        "settings" => %{"url" => "/ping", "headers" => %{"Authorization" => "Bearer abc"}}
      }
    ]
  }

  setup do
    site = create_site!()
    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    maker = create_user_with_permissions!([@area], site_id: site.id)
    mate = create_user_with_permissions!([@area], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Content"}, opts)
    workflow = create_workflow!(%{project_id: project.id, draft: @draft}, opts)

    [maker_role, _mate_role] =
      for user <- [maker, mate] do
        MishkaAutomation.add_member!(
          %{project_id: project.id, user_id: user.id, role: :editor},
          opts
        )
      end

    {:ok, saved} =
      MishkaAutomation.save_template(%{workflow_id: workflow.id, name: "Home", who: :site},
        actor: maker
      )

    %{
      site: site,
      opts: opts,
      admin: admin,
      maker: maker,
      maker_role: maker_role,
      mate: mate,
      project: project,
      workflow: workflow,
      saved: saved,
      stranger:
        create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id),
      master: create_user_with_permissions!(["admin:dashboard:*"])
    }
  end

  defp context(ctx, actor), do: %{actor: actor, site_id: ctx.site.id}

  defp entry(ctx, actor) do
    {:ok, entry} = Template.fetch("saved." <> ctx.saved.id, context(ctx, actor))
    entry
  end

  test "the maker, a site admin and a master rename it; a teammate and another site are refused",
       ctx do
    ref = watch_telemetry([Template.event(:updated)])

    for {actor, name} <- [
          {ctx.maker, "By maker"},
          {ctx.admin, "By admin"},
          {ctx.master, "By master"}
        ] do
      assert {:ok, %{name: ^name, description: "Asks first"}} =
               MishkaAutomation.rename_saved_template(
                 ctx.saved,
                 %{name: name, description: "Asks first"},
                 actor: actor
               )
    end

    saved_id = ctx.saved.id

    assert_received {[:mishka_cms, :automation_templates, :updated], ^ref, %{count: 1},
                     %{id: ^saved_id, action: :rename}}

    for actor <- [ctx.mate, ctx.stranger] do
      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.rename_saved_template(ctx.saved, %{name: "Mine"}, actor: actor)
    end

    assert %{name: "By master"} = entry(ctx, ctx.maker)
  end

  test "a blank or a too long name is refused and the template keeps what it had", ctx do
    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.rename_saved_template(ctx.saved, %{name: ""}, actor: ctx.maker)

    assert {:error, %Ash.Error.Invalid{}} =
             MishkaAutomation.rename_saved_template(ctx.saved, %{name: String.duplicate("a", 81)},
               actor: ctx.maker
             )

    assert %{name: "Home"} = entry(ctx, ctx.maker)
  end

  test "update from its workflow copies the current draft again with no secret", ctx do
    changed =
      put_in(@draft, ["steps", Access.at(0), "settings"], %{
        "url" => "/pong",
        "headers" => %{"Authorization" => "Bearer new", "Accept" => "text/plain"}
      })

    {:ok, _workflow} = MishkaAutomation.save_draft(ctx.workflow, changed, ctx.opts)
    ref = watch_telemetry([Template.event(:updated)])

    assert {:ok, refreshed} = MishkaAutomation.refresh_saved_template(ctx.saved, actor: ctx.maker)

    assert [%{"settings" => settings}] = refreshed.draft["steps"]
    assert settings["url"] == "/pong"
    assert settings["headers"]["Accept"] == "text/plain"
    refute inspect(refreshed.draft) =~ "Bearer"

    saved_id = ctx.saved.id

    assert_received {[:mishka_cms, :automation_templates, :updated], ^ref, %{count: 1},
                     %{id: ^saved_id, action: :refresh}}

    for actor <- [ctx.mate, ctx.stranger] do
      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.refresh_saved_template(ctx.saved, actor: actor)
    end
  end

  test "update from its workflow is refused once the workflow is gone", ctx do
    MishkaAutomation.destroy_workflow!(ctx.workflow, ctx.opts)

    {:ok, [row]} =
      MishkaAutomation.usable_templates(%{site_id: ctx.site.id, id: ctx.saved.id},
        actor: ctx.maker
      )

    assert {:error, %Ash.Error.Invalid{} = error} =
             MishkaAutomation.refresh_saved_template(row, actor: ctx.maker)

    assert Exception.message(error) =~ "gone"
    assert %{source_workflow: :gone, manage?: true} = entry(ctx, ctx.maker)
  end

  test "remove is announced and only the maker, a site admin or a master may", ctx do
    ref = watch_telemetry([Template.event(:removed)])

    for actor <- [ctx.mate, ctx.stranger] do
      assert {:error, %Ash.Error.Forbidden{}} =
               MishkaAutomation.destroy_saved_template(ctx.saved, actor: actor)
    end

    assert :ok = MishkaAutomation.destroy_saved_template(ctx.saved, actor: ctx.maker)
    saved_id = ctx.saved.id

    assert_received {[:mishka_cms, :automation_templates, :removed], ^ref, %{count: 1},
                     %{id: ^saved_id, action: :destroy}}

    assert :error = Template.fetch("saved." <> ctx.saved.id, context(ctx, ctx.admin))
  end

  test "saving is announced", ctx do
    ref = watch_telemetry([Template.event(:saved)])

    {:ok, second} =
      MishkaAutomation.save_template(%{workflow_id: ctx.workflow.id, name: "Second"},
        actor: ctx.admin
      )

    id = second.id
    assert_received {[:mishka_cms, :automation_templates, :saved], ^ref, %{count: 1}, %{id: ^id}}
  end

  test "an entry says whether its person may change it and whether its workflow is readable",
       ctx do
    assert %{manage?: true, source_workflow: :ready} = entry(ctx, ctx.maker)
    assert %{manage?: true, source_workflow: :ready} = entry(ctx, ctx.admin)
    assert %{manage?: false} = entry(ctx, ctx.mate)

    outsider = create_user_with_permissions!([@area], site_id: ctx.site.id)
    assert %{manage?: false} = entry(ctx, outsider)
    assert :error = Template.fetch("saved." <> ctx.saved.id, context(ctx, ctx.stranger))
  end

  test "a maker who lost their role in the workflow's project cannot read it to update", ctx do
    MishkaAutomation.remove_member!(ctx.maker_role, ctx.opts)

    assert %{manage?: true, source_workflow: :hidden} = entry(ctx, ctx.maker)

    assert {:error, %Ash.Error.Invalid{} = error} =
             MishkaAutomation.refresh_saved_template(ctx.saved, actor: ctx.maker)

    assert Exception.message(error) =~ "may read"
  end
end
