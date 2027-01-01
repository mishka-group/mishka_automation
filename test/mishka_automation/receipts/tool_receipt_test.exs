# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Receipts.ToolReceiptTest do
  @moduledoc """
  A workflow's tool step runs through the core's receipts (#341), with the core's own operation
  `runtime:redirect:create` on its real table: the step run keeps the receipt's id, a step whose
  redirect is not what it said is green with a failed receipt, a job run again finds the same
  receipt, and with receipts off, in a sandbox run or for a read there is none and no query more.

  Not async: the core's receipts switch and the node's writer are the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.Engine.Piece
  alias MishkaAutomation.Receipts.{ToolReceipt, Writer}
  alias MishkaAutomation.{Run, StepRun, Tools}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaCmsCore.Agent.Receipts
  alias MishkaCmsCore.Runtime.Redirect

  doctest MishkaAutomation.Receipts.ToolReceipt, import: true

  @create "runtime:redirect:create"
  @read "runtime:redirect:read"
  @kept [:mishka_cms, :agent, :receipt, :stop]
  @areas [
    "admin:dashboard:automation:*",
    "admin:dashboard:runtime:redirect",
    "admin:dashboard:agent:receipts"
  ]

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(@areas, site_id: site.id)
    %{site: site, admin: admin}
  end

  setup :automation_site

  setup ctx do
    Fixture.install!(ctx.site.id)
    Fixture.keep!()

    for tool <- [@create, @read],
        do: {:ok, _} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, Tools.of(tool), :alone)

    %{ref: watch_telemetry([Writer.saved_event(), @kept])}
  end

  defp workflow!(ctx, tool, args, checks) do
    draft = %{
      "meta" => %{"name" => "Old address"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Send the old address on",
          "settings" => %{"tool" => tool, "args" => args},
          "checks" => checks
        }
      ]
    }

    %{project_id: ctx.project.id, draft: draft} |> published_workflow!(opts(ctx)) |> at_level!(4)
  end

  defp ran!(ctx, tool, args, input \\ %{}, checks \\ []) do
    workflow = workflow!(ctx, tool, args, checks)
    run = start_run!(Map.merge(%{workflow_id: workflow.id, input: %{}}, input), opts(ctx))
    drain()

    step_run =
      StepRun
      |> Ash.Query.for_read(:read, %{}, opts(ctx))
      |> Ash.read!()
      |> Enum.find(&(&1.run_id == run.id))

    {Ash.get!(Run, run.id, opts(ctx)), step_run}
  end

  defp to(from), do: %{"from_path" => from, "to" => "/new", "active" => false}

  defp saved!(id) do
    assert_receive {[:mishka_cms, :automation_receipts, :saved], _ref, _count,
                    %{writer: Writer, receipt_ids: [^id]}}

    MishkaAutomation.get_receipt!(id, authorize?: false)
  end

  defp stage(receipt, name), do: Enum.find(receipt.stages, &(&1["name"] == name))

  test "a tool step keeps the receipt of what the CMS verified", ctx do
    {run, step_run} = ran!(ctx, @create, to("/old"))

    assert run.state == :succeeded
    assert "rcpt_" <> _id = step_run.receipt_id

    receipt = saved!(step_run.receipt_id)
    assert receipt.status == :verified
    assert receipt.operation == @create
    assert receipt.source == :system
    assert receipt.site_id == ctx.site.id
    assert receipt.actor_id == ctx.admin.id
    assert receipt.subject_id == step_run.output["id"]
    assert stage(receipt, "db_read_back")["status"] == "verified"
    assert stage(receipt, "broadcast_published")["status"] == "verified"
  end

  test "a tool that answers ok while the row says otherwise ends green with a failed receipt",
       ctx do
    Fixture.move_new_redirects!()
    {run, step_run} = ran!(ctx, @create, to("/old"))

    assert run.state == :succeeded
    assert step_run.state == :succeeded
    assert step_run.output["to"] == "/new"

    receipt = saved!(step_run.receipt_id)
    assert receipt.status == :failed
    assert %{"status" => "failed", "reason" => "mismatch"} = stage(receipt, "db_read_back")

    assert %{"name" => "db_read_back"} =
             MishkaAutomation.Receipts.stopped_at(receipt.stages, receipt.required)

    # An agent that acts as the same person is told the same; one who may not read it is not.
    assert ToolReceipt.summary(step_run.receipt_id, ctx.admin) == %{
             "id" => step_run.receipt_id,
             "status" => "failed",
             "stopped_at" => "db_read_back"
           }

    other =
      create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    assert ToolReceipt.summary(step_run.receipt_id, other) == nil
  end

  test "a step checked by its receipt goes on when the CMS verified it, else a person decides",
       ctx do
    checks = [%{"check" => "cms.receipt"}]
    {run, step_run} = ran!(ctx, @create, to("/old"), %{}, checks)
    assert run.state == :succeeded
    assert [%{status: :pass, check: "cms.receipt"} = passed] = checked(ctx, step_run)
    assert passed.evidence["receipt"] == step_run.receipt_id

    Fixture.move_new_redirects!()
    {run, step_run} = ran!(ctx, @create, to("/other"), %{}, checks)
    assert run.state == :waiting
    assert step_run.state == :succeeded
    assert [%{status: :fail}] = checked(ctx, step_run)

    assert [%{decision: %{"review" => "checks", "body" => body}}] =
             MishkaAutomation.Wait
             |> Ash.Query.filter(run_id == ^run.id and state == :open)
             |> Ash.read!(opts(ctx))

    assert unmarked(body) =~
             "The CMS did not verify it: it stopped at Read back from the database."

    Receipts.switch(false)
    {run, step_run} = ran!(ctx, @create, to("/off"), %{}, checks)
    assert run.state == :succeeded
    assert [%{status: :skipped}] = checked(ctx, step_run)
  end

  defp checked(ctx, step_run) do
    MishkaAutomation.StepCheck
    |> Ash.Query.filter(step_run_id == ^step_run.id)
    |> Ash.read!(opts(ctx))
  end

  test "a tool that failed leaves its receipt on the failed step", ctx do
    {_run, %{state: :succeeded}} = ran!(ctx, @create, to("/old"))
    {run, step_run} = ran!(ctx, @create, to("/old"))

    assert run.state == :failed
    assert step_run.state == :failed
    assert words(step_run.error || "") != ""

    assert {:ok, %{status: :failed} = receipt} = Receipts.get(step_run.receipt_id, ctx.admin)
    assert %{name: :action_committed} = Enum.find(receipt.stages, &(&1.status == :failed))
  end

  test "a job run again finds the receipt of the first, and leaves no second", ctx do
    piece = %{
      run_id: Ash.UUIDv7.generate(),
      site_id: ctx.site.id,
      actor_id: ctx.admin.id,
      actor: ctx.admin,
      step: %{
        "id" => "use",
        "type" => "cms.tool_call",
        "settings" => %{"tool" => @create, "args" => to("/old")}
      },
      visit: 1,
      attempt: 1,
      data: %{}
    }

    assert {:done, %{outcome: "ok", receipt_id: "rcpt_" <> _rest = id}} = first = Piece.run(piece)
    assert Piece.run(piece) == first

    assert_received {[:mishka_cms, :agent, :receipt, :stop], _ref, _measured, %{id: ^id}}
    refute_received {[:mishka_cms, :agent, :receipt, :stop], _ref, _measured, _metadata}
    assert [_one] = Ash.read!(Redirect, opts(ctx))
  end

  test "a read, a sandbox run and a site that keeps no receipts leave none", ctx do
    {%{state: :succeeded}, read} = ran!(ctx, @read, %{})
    assert read.receipt_id == nil

    {%{state: :succeeded}, tried} = ran!(ctx, @create, to("/tried"), %{sandbox: true})
    assert tried.recorded
    assert tried.receipt_id == nil

    Receipts.switch(false)
    {%{state: :succeeded}, off} = ran!(ctx, @create, to("/off"))
    assert off.receipt_id == nil
    refute_received {[:mishka_cms, :agent, :receipt, :stop], _ref, _measured, _metadata}
  end

  test "with receipts off a tool makes the queries it made before, and with them one more", ctx do
    tool = Tools.of(@create)
    run = fn from -> queries(fn -> Tools.Run.kept(tool, to(from), opts(ctx)) end) end

    Receipts.switch(false)
    {{{:ok, _redirect}, nil}, off} = run.("/one")

    {{:ok, _redirect}, plain} =
      queries(fn ->
        Redirect
        |> Ash.Changeset.for_create(:create, to("/two"), opts(ctx))
        |> Ash.create(opts(ctx))
      end)

    Receipts.switch(true)
    {{{:ok, _redirect}, id}, on} = run.("/three")

    assert "rcpt_" <> _rest = id
    assert off == plain
    assert on == plain ++ ["cms_redirects"]
  end
end
