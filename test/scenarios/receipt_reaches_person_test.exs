# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.HearsReceipt do
  @moduledoc false
  def call(data) do
    if test = Process.whereis(:hears_receipt), do: send(test, {:finished, data})
    {:reply, data}
  end
end

defmodule MishkaAutomation.Scenarios.ReceiptReachesPersonTest do
  @moduledoc """
  A tool answered ok and its row says something else (#84): a real workflow sends an old address on,
  something on the database moves it, and

    * the workflow made from "Look at a change the CMS could not verify" starts once on its receipt
      and asks a person, with ids and names on the card and no value;
    * an alert on receipts opens one card that leads to the receipt;
    * the check `cms.receipt` fails the step's receipt;
    * a workflow that listens on the receipts its own tool step makes does not start itself.

  A change that landed asks nobody.

  Not async: the core's receipts switch, the taps and the node's writer are the node's.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Alert, StepRun, Tools, Wait}
  alias MishkaAutomation.Evals.Grader
  alias MishkaAutomation.Events
  alias MishkaAutomation.Receipts.{Check, Finished, Writer}
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.Test.Receipts, as: Fixture
  alias MishkaAutomation.Triggers.Taps

  @create "runtime:redirect:create"
  @areas [
    "admin:dashboard:automation:*",
    "admin:dashboard:runtime:redirect",
    "admin:dashboard:agent:receipts"
  ]

  setup_all do
    MishkaInstaller.Event.Discovery.refresh()
  end

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(@areas, site_id: site.id)
    Fixture.install!(site.id)
    Fixture.keep!()
    {:ok, _} = StandIns.set_tool_policy(admin, site.id, Tools.of(@create), :alone)
    project = create_project!(name: "Addresses", actor: admin, tenant: site.id)

    on_exit(fn ->
      Taps.put(site.id, %{})
      :sys.get_state(Taps)
    end)

    %{site: site, admin: admin, project: project, heard: watch_telemetry([Taps.heard_event()])}
  end

  defp looks!(ctx, answers) do
    {:ok, workflow} =
      "check_receipts"
      |> MishkaAutomation.create_from_template!(
        %{answers: Map.put(answers, "approver", "user:" <> ctx.admin.id)},
        opts(ctx)
      )
      |> MishkaAutomation.publish_workflow(%{}, opts(ctx))

    :sys.get_state(Taps)
    workflow
  end

  defp sends!(ctx, more \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Old address"},
      "triggers" => [%{"type" => "manual"} | more[:triggers] || []],
      "groups" => [%{"key" => "g", "name" => "g"} | more[:groups] || []],
      "steps" => [
        %{
          "id" => "use",
          "group" => "g",
          "type" => "cms.tool_call",
          "name" => "Send the old address on",
          "settings" => %{
            "tool" => @create,
            "args" => %{"from_path" => "/old", "to" => "/new", "active" => false}
          }
        }
        | more[:steps] || []
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    :sys.get_state(Taps)
    workflow
  end

  # Runs it, saves its receipt and waits until the tap heard it: the outcome it says.
  defp ran!(ctx, workflow) do
    run = start_run!(%{workflow_id: workflow.id, input: %{}}, opts(ctx))
    drain()
    Writer.flush()
    outcome = heard!(ctx)
    drain()
    {run, outcome}
  end

  defp heard!(ctx) do
    {event, ref, site_id} = {Finished.event(), ctx.heard, ctx.site.id}
    assert_receive {_name, ^ref, _count, %{event: ^event, site_id: ^site_id, outcome: outcome}}
    outcome
  end

  defp runs(ctx, workflow),
    do:
      opts(ctx) |> MishkaAutomation.list_runs!() |> Enum.filter(&(&1.workflow_id == workflow.id))

  defp cards(ctx, purpose) do
    Wait
    |> Ash.Query.filter(purpose == ^purpose)
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "a person is asked once, with names and no value", ctx do
    looks = looks!(ctx, %{"by" => "anyone", "operation" => @create})
    Fixture.move_new_redirects!()

    {run, :queued} = ran!(ctx, sends!(ctx))
    assert %{state: :succeeded} = Ash.get!(MishkaAutomation.Run, run.id, opts(ctx))

    [step] = StepRun |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))
    assert [look] = runs(ctx, looks)
    assert %{"status" => "failed", "stopped_at" => "db_read_back"} = look.input
    assert look.input["id"] == step.receipt_id
    assert look.signal_depth == 1

    assert [card] = Enum.filter(cards(ctx, :step), &(&1.run_id == look.id))
    assert card.title == @create
    assert card.decision["body"] =~ step.receipt_id
    refute JSON.encode!(card.decision) =~ "/somewhere-else"

    {:ok, options} = Grader.options(Check, %{})
    outcome = %{data: %{"receipt" => %{"id" => step.receipt_id}}}
    assert %{status: :fail} = Check.grade(outcome, options, %{site_id: ctx.site.id})

    [saved] = Ash.read!(MishkaAutomation.Receipt, tenant: ctx.site.id, authorize?: false)
    Finished.tell([Map.from_struct(saved)], ctx.site.id)
    assert heard!(ctx) == :queued
    drain()
    assert [_the_same] = runs(ctx, looks)
  end

  test "the template needs the receipts on, and says so while they are off" do
    connected? = fn ->
      {:ok, module} = MishkaAutomation.Plugins.fetch(:templates, "check_receipts")
      [%{kind: :setup, check: check}] = module.info().needs
      check.connected?(nil)
    end

    assert connected?.()
    MishkaCmsCore.Agent.Receipts.switch(false)
    refute connected?.()

    assert MishkaAutomation.Template.KeepReceipts.path() ==
             "/admin/dashboard/settings?tab=general"
  end

  test "a change that landed asks nobody, and neither does another operation", ctx do
    looks = looks!(ctx, %{"by" => "anyone"})
    ran!(ctx, sends!(ctx))
    assert runs(ctx, looks) == []
  end

  test "only an agent's changes, unless everyone's are asked for", ctx do
    looks = looks!(ctx, %{})
    Fixture.move_new_redirects!()
    ran!(ctx, sends!(ctx))
    assert runs(ctx, looks) == []
  end

  test "a workflow is not started by the receipt of its own step", ctx do
    Fixture.move_new_redirects!()

    workflow =
      sends!(ctx, %{
        triggers: [
          %{
            "key" => "checked",
            "type" => "event",
            "group" => "look",
            "settings" => %{"event" => Finished.event()}
          }
        ],
        groups: [%{"key" => "look", "name" => "Look"}],
        steps: [
          %{
            "id" => "ask",
            "group" => "look",
            "type" => "approval",
            "name" => "Ask",
            "settings" => %{"prompt" => "Right?", "answered_by" => ["user:" <> ctx.admin.id]}
          }
        ]
      })

    log = ExUnit.CaptureLog.capture_log(fn -> ran!(ctx, workflow) end)

    assert [_by_hand] = runs(ctx, workflow)
    assert log =~ "it was caused by its own run"
  end

  test "a plugin on the event is told names, and no value", ctx do
    :ok = plug_in(Events.receipt_finished(), MishkaAutomation.Test.Hooks.HearsReceipt)
    Process.register(self(), :hears_receipt)
    Fixture.move_new_redirects!()
    start_run!(%{workflow_id: sends!(ctx).id, input: %{}}, opts(ctx))
    drain()
    Writer.flush()

    assert_receive {:finished, %{status: "failed", stopped_at: "db_read_back"} = told}

    assert told |> Map.keys() |> Enum.map(&to_string/1) |> Enum.sort() ==
             Enum.sort(Finished.fields())
  end

  test "an alert opens one card that leads to the receipt", ctx do
    MishkaAutomation.create_alert!(
      %{name: "Broken changes", source: "receipt", more_than: 0, within: 5, quiet: false}
      |> Map.merge(%{people: [ctx.admin.id], deliver: ["card"]}),
      opts(ctx)
    )

    Fixture.move_new_redirects!()
    run = start_run!(%{workflow_id: sends!(ctx).id, input: %{}}, opts(ctx))
    drain()
    Writer.flush()
    AshOban.Test.schedule_and_run_triggers({Alert, :check}, with_recursion: true)

    [step] = StepRun |> Ash.Query.filter(run_id == ^run.id) |> Ash.read!(opts(ctx))
    assert [card] = cards(ctx, :alert)
    assert card.title =~ "Receipt failed: #{@create} stopped at Read back from the database"
    assert card.decision["link"] =~ step.receipt_id
  end
end
