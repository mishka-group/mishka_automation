# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Engine.ConnectionUsersTest do
  @moduledoc """
  A connection's "Who may use it" is obeyed where a step opens it: a workflow of another project,
  or of another person under "Only me", fails with the plain sentence; a run that started by itself
  is refused when "Runs that start by themselves" is off; calls over "Calls a minute, at most" are
  held. Everyone on the site, the default, changes nothing.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  import Req.Test, only: [set_req_test_to_shared: 1]

  @base "https://93.184.215.14"
  @refused [:mishka_cms, :automation_connection, :refused]

  setup :set_req_test_to_shared

  setup do
    test = self()

    stub_net(fn conn ->
      send(test, {:request_left, conn.request_path})
      Req.Test.json(conn, %{"ok" => true})
    end)

    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    other = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]

    %{
      site: site,
      admin: admin,
      other: other,
      opts: opts,
      shop: create_project!(%{name: "Shop"}, opts),
      blog: create_project!(%{name: "Blog"}, opts)
    }
  end

  defp connection!(ctx, attrs, actor \\ nil) do
    MishkaAutomation.create_connection!(
      Map.merge(
        %{name: "Warehouse API", kind: "api_key", base_url: @base, secret: "a-long-secret-1"},
        attrs
      ),
      actor: actor || ctx.admin,
      tenant: ctx.site.id
    )
  end

  defp workflow!(ctx, project, attempts \\ 1) do
    draft = %{
      "meta" => %{"name" => "Ask the warehouse"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "stock",
          "group" => "main",
          "type" => "http",
          "name" => "Read the stock",
          "retry" => %{"max_attempts" => attempts},
          "settings" => %{"connection" => "Warehouse API", "url" => "/stock"}
        }
      ]
    }

    %{project_id: project.id, draft: draft}
    |> published_workflow!(ctx.opts)
    |> at_level!(4)
  end

  defp start!(ctx, workflow, started_by_kind \\ :person) do
    run = start_run!(%{workflow_id: workflow.id}, ctx.opts)
    Ash.Seed.update!(run, %{started_by_kind: started_by_kind})
    drain()
    MishkaAutomation.get_run!(run.id, ctx.opts)
  end

  test "everyone on the site is the default and changes nothing", ctx do
    assert %{who: :site, unattended: true, calls_per_minute: nil} = connection!(ctx, %{})

    assert start!(ctx, workflow!(ctx, ctx.blog)).state == :succeeded
    assert_received {:request_left, "/stock"}
  end

  @tag :capture_log
  test "a workflow outside the allowed projects fails with the plain sentence", ctx do
    ref = watch_telemetry([@refused])
    connection!(ctx, %{who: :projects, project_ids: [ctx.shop.id]})

    run = start!(ctx, workflow!(ctx, ctx.blog))

    assert run.state == :failed
    assert run.error =~ "This connection may not be used here."
    refute_received {:request_left, _path}
    assert_received {@refused, ^ref, _, %{why: :not_here}}

    assert start!(ctx, workflow!(ctx, ctx.shop)).state == :succeeded
    assert_received {:request_left, "/stock"}
  end

  @tag :capture_log
  test "a refusal of who may use it is final: the step's retry rule does not try again", ctx do
    ref = watch_telemetry([@refused])
    connection!(ctx, %{who: :projects, project_ids: [ctx.shop.id], unattended: false})

    assert start!(ctx, workflow!(ctx, ctx.blog, 3)).state == :failed
    assert_received {@refused, ^ref, _, %{why: :not_here}}
    refute_received {@refused, ^ref, _, _meta}

    assert start!(ctx, workflow!(ctx, ctx.shop, 3), :schedule).state == :failed
    assert_received {@refused, ^ref, _, %{why: :unattended}}
    refute_received {@refused, ^ref, _, _meta}
  end

  test "the projects named are the site's own, and at least one", ctx do
    assert {:error, %Ash.Error.Invalid{errors: [%{field: :project_ids} = none]}} =
             MishkaAutomation.create_connection(
               %{
                 name: "A",
                 kind: "api_key",
                 base_url: @base,
                 secret: "a-long-secret-1",
                 who: :projects
               },
               ctx.opts
             )

    assert none.message =~ "at least one project"

    elsewhere = create_site!()

    stranger =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: elsewhere.id)

    theirs = create_project!(%{name: "Theirs"}, actor: stranger, tenant: elsewhere.id)

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :project_ids} = foreign]}} =
             MishkaAutomation.create_connection(
               %{
                 name: "B",
                 kind: "api_key",
                 base_url: @base,
                 secret: "a-long-secret-1",
                 who: :projects,
                 project_ids: [theirs.id]
               },
               ctx.opts
             )

    assert foreign.message =~ "projects of this site"
  end

  @tag :capture_log
  test "Only me refuses another person's workflow and lets its own through", ctx do
    connection = connection!(ctx, %{who: :owner}, ctx.other)
    assert connection.owner_id == ctx.other.id

    run = start!(ctx, workflow!(ctx, ctx.shop))
    assert run.state == :failed
    assert run.error =~ "This connection may not be used here."

    MishkaAutomation.destroy_connection!(connection, actor: ctx.admin, tenant: ctx.site.id)
    assert connection!(ctx, %{who: :owner}).owner_id == ctx.admin.id
    assert start!(ctx, workflow!(ctx, ctx.shop)).state == :succeeded
  end

  @tag :capture_log
  test "a run that started by itself is refused when its runs may not use it", ctx do
    ref = watch_telemetry([@refused])
    connection = connection!(ctx, %{unattended: false})
    workflow = workflow!(ctx, ctx.shop)

    run = start!(ctx, workflow, :schedule)
    assert run.state == :failed
    assert run.error =~ "may not be used by a run that started by itself"
    assert_received {@refused, ^ref, _, %{why: :unattended}}

    assert start!(ctx, workflow).state == :succeeded

    MishkaAutomation.update_connection!(connection, %{unattended: true}, ctx.opts)
    assert start!(ctx, workflow, :webhook).state == :succeeded
  end

  @tag :capture_log
  test "calls over the minute's limit are held", ctx do
    ref = watch_telemetry([@refused])
    connection!(ctx, %{calls_per_minute: 1})
    workflow = workflow!(ctx, ctx.shop)

    assert start!(ctx, workflow).state == :succeeded
    assert_received {:request_left, "/stock"}

    run = start!(ctx, workflow)
    assert run.state == :failed
    assert unmarked(run.error) =~ "made its 1 calls of this minute"
    refute_received {:request_left, _path}
    assert_received {@refused, ^ref, _, %{why: :busy}}
  end
end
