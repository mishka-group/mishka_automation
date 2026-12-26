# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JournalTrimTest do
  @moduledoc """
  The nightly trim takes a site's journal and log lines older than the site keeps them, and the
  runs stay.
  """
  # The settings cache and the app config are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.{ChannelEvent, RunEvent}
  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Resources.Actions.{TrimJournal, TrimKept}
  alias MishkaAutomation.Settings.SiteLimits

  require Ash.Query

  setup :automation_site

  setup do
    %{other: create_site!()}
  end

  defp draft(groups \\ nil) do
    %{
      "meta" => %{"name" => "Ops"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => groups || [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "wait",
          "group" => (groups && hd(groups)["key"]) || "main",
          "type" => "delay",
          "name" => "Wait",
          "settings" => %{"seconds" => 1}
        }
      ]
    }
  end

  defp published!(ctx, draft \\ draft()) do
    %{project_id: ctx.project.id, draft: draft}
    |> published_workflow!(opts(ctx))
  end

  test "the nightly trims run as jobs for every active site", _ctx do
    AshOban.schedule(RunEvent, :trim)
    AshOban.schedule(RunEvent, :trim_kept)
    AshOban.schedule(MishkaAutomation.Signal, :trim)

    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: :automation, with_safety: false, with_recursion: true)
  end

  test "the nightly job takes what each site's chats told longer ago than its account keeps it",
       ctx do
    told =
      for site <- [ctx.site, ctx.other], into: %{} do
        account = site |> connected() |> Generator.generate()
        {site.id, %{old: told!(account, "Old"), new: told!(account, "New")}}
      end

    old = Enum.map(told, fn {_site_id, %{old: old}} -> Ecto.UUID.dump!(old.id) end)

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_channel_events SET inserted_at = now() - interval '91 days' WHERE id = ANY($1)",
      [old]
    )

    AshOban.schedule(ChannelEvent, :trim)

    assert %{failure: 0, discard: 0} =
             Oban.drain_queue(queue: :automation, with_safety: false, with_recursion: true)

    for {site_id, %{new: new}} <- told do
      assert [left] = Ash.read!(ChannelEvent, tenant: site_id, authorize?: false, page: false)
      assert left.id == new.id
    end

    by_hand = Ash.ActionInput.for_action(ChannelEvent, :trim, %{}, tenant: ctx.site.id)

    for actor <- [ctx.admin, create_user_with_permissions!(["*"])],
        do: assert({:error, %Ash.Error.Forbidden{}} = Ash.run_action(by_hand, actor: actor))
  end

  defp connected(site) do
    writer =
      create_user_with_permissions!(["admin:dashboard:automation:channels:write"],
        site_id: site.id
      )

    Generator.channel_account(actor: writer, tenant: site.id)
  end

  defp told!(account, text) do
    Ash.create!(
      ChannelEvent,
      %{
        account_id: account.id,
        event_id: text,
        kind: :direct,
        text: text,
        at: DateTime.utc_now()
      },
      action: :keep,
      tenant: account.site_id,
      authorize?: false
    )
  end

  test "the nightly trim takes a site's journal lines older than its days, and the runs stay",
       ctx do
    workflow = published!(ctx)
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    line = fn ->
      Ash.create!(RunEvent, %{run_id: run.id, kind: "log", message: "A line."},
        action: :write,
        tenant: ctx.site.id,
        authorize?: false
      )
    end

    old = line.()
    kept = line.()

    MishkaAutomation.Repo.query!(
      "UPDATE mishka_automation_run_events SET at = now() - interval '40 days' WHERE seq = $1",
      [old.seq]
    )

    rows = SiteLimits.rows(ctx.site.id)
    {:ok, _} = SiteLimits.save(ctx.admin, ctx.site.id, rows, %{"journal_days" => 30})

    ref = watch_telemetry([TrimJournal.trimmed_event()])

    assert {:ok, 1} =
             RunEvent
             |> Ash.ActionInput.for_action(:trim, %{}, tenant: ctx.site.id, authorize?: false)
             |> Ash.run_action()

    assert_receive {_event, ^ref, %{count: 1}, %{days: 30}}

    left =
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id)
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
      |> Enum.map(& &1.seq)

    assert kept.seq in left
    refute old.seq in left
    assert MishkaAutomation.get_run!(run.id, opts(ctx))
  end

  test "a workflow's own days forget its old runs' lines and step data; the runs and steps stay",
       ctx do
    short = published!(ctx) |> Ash.Seed.update!(%{keep_days: 30})
    long = published!(ctx) |> Ash.Seed.update!(%{keep_days: 90})
    ended = DateTime.add(DateTime.utc_now(), -40, :day)

    runs =
      for workflow <- [short, long], into: %{} do
        run =
          %{workflow_id: workflow.id}
          |> start_run!(opts(ctx))
          |> Ash.Seed.update!(%{state: :succeeded, finished_at: ended})

        Ash.create!(RunEvent, %{run_id: run.id, kind: "log", message: "A line."},
          action: :write,
          tenant: ctx.site.id,
          authorize?: false
        )

        Ash.Seed.seed!(MishkaAutomation.StepRun, %{
          run_id: run.id,
          site_id: ctx.site.id,
          step_id: "wait",
          type: "delay",
          state: :succeeded,
          key: "wait:1:1",
          execution_id: "#{run.id}:wait:1:1",
          input: %{"seconds" => 1},
          output: %{"waited" => true}
        })

        {workflow.keep_days, run}
      end

    ref = watch_telemetry([TrimKept.trimmed_event()])

    assert {:ok, _forgotten} =
             RunEvent
             |> Ash.ActionInput.for_action(:trim_kept, %{},
               tenant: ctx.site.id,
               authorize?: false
             )
             |> Ash.run_action()

    assert_receive {_event, ^ref, %{lines: lines, steps: 1}, %{site_id: site_id}}
    assert lines >= 1 and site_id == ctx.site.id

    lines_of = fn run ->
      RunEvent
      |> Ash.Query.filter(run_id == ^run.id and kind == "log")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    steps_of = fn run ->
      MishkaAutomation.StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == "wait")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)
    end

    assert lines_of.(runs[30]) == []
    assert [%{input: nil, output: nil, state: :succeeded}] = steps_of.(runs[30])
    assert MishkaAutomation.get_run!(runs[30].id, opts(ctx))

    assert [_kept] = lines_of.(runs[90])
    assert [%{input: %{"seconds" => 1}}] = steps_of.(runs[90])
  end

  test "trimming the journal is the night's job, never a person's", ctx do
    workflow = published!(ctx)
    run = start_run!(%{workflow_id: workflow.id}, opts(ctx))

    line =
      Ash.create!(RunEvent, %{run_id: run.id, kind: "log", message: "A line."},
        action: :write,
        tenant: ctx.site.id,
        authorize?: false
      )

    for action <- [:trim, :trim_kept] do
      assert {:error, %Ash.Error.Forbidden{}} =
               RunEvent
               |> Ash.ActionInput.for_action(action, %{}, opts(ctx))
               |> Ash.run_action()
    end

    assert {:error, %Ash.Error.Forbidden{}} =
             line
             |> Ash.Changeset.for_destroy(:trimmed, %{}, opts(ctx))
             |> Ash.destroy()

    assert [_kept] =
             RunEvent
             |> Ash.Query.filter(run_id == ^run.id and kind == "log")
             |> Ash.read!(tenant: ctx.site.id, authorize?: false)
  end
end
