# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Tools.RightsTest do
  @moduledoc """
  A workflow says before it runs that the person it runs as may not use one of its tools (#318): in
  its Audit, at the start of a run and to the person who takes a template, as a master, a site admin
  with the right and one without it.
  """
  # The stand-in blog is the node's.
  use MishkaAutomation.Test.Case, async: false

  import ExUnit.CaptureLog

  alias MishkaAutomation.{HubServer, HubSignIn, Template, Tools.Rights}
  alias MishkaAutomation.Test.BlogDesk
  alias MishkaAutomationWeb.Builder.{Audit, Document}
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsCore.Accounts.AdminSite

  @tool "blog:blog_post:create"
  @sentence "The person this runs as may not create a blog post."
  @blog "admin:dashboard:blog:post"
  @automation "admin:dashboard:automation:*"

  setup do
    BlogDesk.install!()
  end

  setup :automation_site

  setup ctx do
    with_right = create_user_with_permissions!([@automation, @blog], site_id: ctx.site.id)
    master = create_user_with_permissions!(["*"])
    :ok = AdminSite.keep(master, ctx.site.id)
    %{without: ctx.admin, with: with_right, master: master}
  end

  defp step(id, group, type, settings),
    do: %{"id" => id, "group" => group, "type" => type, "name" => id, "settings" => settings}

  @args %{"title" => "One", "slug" => "one", "content" => "x"}
  defp post(id \\ "post", group \\ "g"),
    do: step(id, group, "cms.tool_call", %{"tool" => @tool, "args" => @args})

  defp draft(steps, more \\ %{}) do
    groups =
      for key <- steps |> Enum.map(& &1["group"]) |> Enum.uniq(),
          do: %{"key" => key, "name" => key}

    Map.merge(
      %{
        "meta" => %{"name" => "Rights"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => groups,
        "steps" => steps
      },
      more
    )
  end

  # The post stands on one way of a condition: the other calls an address.
  defp on_a_branch do
    condition = %{"value" => "input.go", "is" => "not_empty"}

    draft(
      [
        step("first", "a", "flow.log", %{"message" => "m"}),
        post("post", "b"),
        step("else", "c", "flow.log", %{"message" => "Nothing to do"})
      ],
      %{
        "pipes" => [
          %{"from" => "a", "to" => "b", "kind" => "condition", "condition" => condition},
          %{"from" => "a", "to" => "c"}
        ]
      }
    )
  end

  defp published!(ctx, draft, owner) do
    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx, owner))
    |> at_level!(2)
  end

  defp start(ctx, workflow, person, attrs \\ %{}),
    do:
      attrs |> Map.put(:workflow_id, workflow.id) |> MishkaAutomation.start_run(opts(ctx, person))

  defp said({:error, %{errors: errors}}), do: Enum.map(errors, &unmarked(Exception.message(&1)))

  defp findings(ctx, draft, person, workflow_id \\ nil) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()

    graph
    |> Graph.dump()
    |> Audit.findings(%{actor: person, site_id: ctx.site.id, id: workflow_id})
    |> Enum.filter(&(&1.rule == "no_right"))
  end

  defp may!(user, names),
    do:
      user
      |> Ash.Changeset.for_update(
        :assign_permissions,
        %{permission_ids: Enum.map(names, &named_permission!(&1).id)},
        authorize?: false,
        tenant: user.site_id
      )
      |> Ash.update!()

  defp fresh!(user),
    do: user.__struct__ |> Ash.get!(user.id, authorize?: false, load: [:permissions])

  test "the Audit warns on the step, by who the workflow runs as", ctx do
    draft = draft([post()])

    assert [%{level: :warning, node: "post", message: message, fixes: []}] =
             findings(ctx, draft, ctx.without)

    assert unmarked(message) == @sentence
    assert findings(ctx, draft, ctx.with) == []
    assert findings(ctx, draft, ctx.master) == []

    # A saved workflow runs as its owner, whoever edits it.
    theirs = published!(ctx, draft, ctx.without)
    assert [_one] = findings(ctx, draft, ctx.with, theirs.id)
    assert [_one] = findings(ctx, draft, ctx.master, theirs.id)

    own = published!(ctx, draft, ctx.with)
    assert findings(ctx, draft, ctx.without, own.id) == []
  end

  test "a tool of a server each person signs in to asks for its owner's own sign-in", ctx do
    server =
      Ash.Seed.seed!(HubServer, %{
        site_id: ctx.site.id,
        name: "Issues",
        prefix: "issues",
        kind: "mcp",
        url: "https://issues.example.com/mcp",
        auth: "oauth",
        health: :healthy,
        tools: [%{"name" => "list_issues"}]
      })

    calls = draft([step("read", "g", "cms.tool_call", %{"tool" => "outside:issues:list_issues"})])

    for person <- [ctx.with, ctx.master] do
      assert [%{node: "read", message: message, suggestion: suggestion}] =
               findings(ctx, calls, person)

      assert unmarked(message) ==
               ~s(Each person signs in to "Issues" by themselves, and the person this runs as has not.)

      assert suggestion =~ "presses Sign in"

      Ash.Seed.seed!(HubSignIn, %{
        site_id: ctx.site.id,
        server_id: server.id,
        user_id: person.id,
        sealed_token: "sealed"
      })

      assert findings(ctx, calls, person) == []
    end
  end

  test "a run is refused at its start with that sentence, and one line in the server log", ctx do
    workflow = published!(ctx, draft([post()]), ctx.with)
    ref = watch_telemetry([[:mishka_cms, :automation_run, :refused]])

    log =
      capture_log(fn ->
        assert [said] = ctx |> start(workflow, ctx.without) |> said()
        assert said =~ @sentence
      end)

    assert [line] = log |> String.split("\n") |> Enum.filter(&(&1 =~ "[warning]"))
    assert line =~ "may not use #{@tool}"
    refute log =~ "Ash.Error"
    refute log =~ "[error]"
    assert_received {[:mishka_cms, :automation_run, :refused], ^ref, _, %{check: :rights}}

    assert MishkaAutomation.list_runs!(opts(ctx)) == []

    for person <- [ctx.with, ctx.master] do
      assert {:ok, _run} = start(ctx, workflow, person)
    end

    # A sandbox run calls no tool.
    assert {:ok, _run} = start(ctx, workflow, ctx.without, %{sandbox: true})
  end

  test "taking the right away after the publish refuses the next run", ctx do
    workflow = published!(ctx, draft([post()]), ctx.with)
    assert {:ok, _run} = start(ctx, workflow, ctx.with)

    may!(ctx.with, [@automation])
    taken = fresh!(ctx.with)

    assert [said] = ctx |> start(workflow, taken) |> said()
    assert said =~ @sentence
    assert [_one] = findings(ctx, draft([post()]), ctx.master, workflow.id)

    may!(ctx.with, [@automation, @blog])
    assert {:ok, _run} = start(ctx, workflow, fresh!(ctx.with))
  end

  test "a step on a branch only warns, and a run that never comes to it ends well", ctx do
    draft = on_a_branch()
    workflow = published!(ctx, draft, ctx.without)

    assert [%{node: "post"}] = findings(ctx, draft, ctx.without, workflow.id)
    assert {:ok, run} = start(ctx, workflow, ctx.without, %{input: %{}})
    drain()
    assert MishkaAutomation.get_run!(run.id, opts(ctx)).state == :succeeded
  end

  test "a tool of the hub's own door is read from what the hub offers the person", ctx do
    user = create_user_with_permissions!([], site_id: ctx.site.id)
    MishkaCmsCore.Install.Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")

    assert %{"knowledge.save" => sentence} = Rights.lacking(["knowledge.save"], user, ctx.site.id)
    assert unmarked(sentence) == ~s(The person this runs as may not use "Knowledge: save".)

    for person <- [ctx.without, ctx.master],
        do: assert(Rights.lacking(["knowledge.save"], person, ctx.site.id) == %{})
  end

  test "the person's rights are read once, however many steps call a tool", ctx do
    many = draft(for n <- 1..12, do: post("post#{n}"))
    one = draft([post()])

    unread = %{
      ctx.without
      | permissions: %Ash.NotLoaded{field: :permissions, type: :relationship}
    }

    tables = fn draft, person, found ->
      {^found, tables} = queries(fn -> ctx |> findings(draft, person) |> length() end)
      tables
    end

    # The site's rules are kept in memory from the first read on.
    _first = tables.(one, ctx.without, 1)

    assert tables.(many, ctx.without, 12) == tables.(one, ctx.without, 1)

    # The one read of a person whose permissions are not loaded yet.
    assert length(tables.(many, unread, 12)) == length(tables.(one, ctx.without, 1)) + 1

    [few, more] =
      for draft <- [one, many] do
        workflow = published!(ctx, draft, ctx.with)
        {{:error, _refused}, tables} = queries(fn -> start(ctx, workflow, ctx.without) end)
        tables
      end

    assert few == more
  end

  test "a person who takes a template reads what they may not do", ctx do
    {:ok, entry} = Template.fetch("url_to_draft", %{actor: ctx.without, site_id: ctx.site.id})

    assert [sentence] = Template.lacking(entry, ctx.site.id, ctx.without)
    assert unmarked(sentence) == @sentence
    assert Template.lacking(entry, ctx.site.id, ctx.with) == []
    assert Template.lacking(entry, ctx.site.id, ctx.master) == []
    assert Template.lacking(entry, nil, ctx.master) == []
  end

  test "the template's workflow is refused before it reads the page or pays a model", ctx do
    workflow =
      "url_to_draft"
      |> MishkaAutomation.create_from_template!(
        %{answers: %{"approver" => "role:editor"}},
        opts(ctx, ctx.with)
      )
      |> MishkaAutomation.publish_workflow!(%{}, opts(ctx, ctx.with))

    input = %{input: %{"url" => "http://93.184.215.14/news"}}
    assert [said] = ctx |> start(workflow, ctx.without, input) |> said()
    assert said =~ @sentence
    assert {:ok, _run} = start(ctx, workflow, ctx.with, input)
  end
end
