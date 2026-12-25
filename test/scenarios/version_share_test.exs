# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.VersionShareTest do
  @moduledoc """
  A draft takes half of a workflow's runs beside its live version (#342): it writes a title, a person answers
  the card with it, and what the runs of both came to is counted. It does harm in one of four ways and is taken
  back by itself, or a person makes it live. Which run takes which version is read from the run's id, so a test
  starts runs until it has as many of each as it wants.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Factory

  require Ash.Query

  alias MishkaAutomation.Learning.Share
  alias MishkaAutomation.{Run, Scope, Topics, Version, VersionShare, Wait, Workflow}
  alias MishkaAutomationWeb.Builder.Document
  alias MishkaCmsBuilder.Graph

  @short %{
    "check" => "rule.length",
    "options" => %{"path" => "output.message", "most" => 20}
  }

  setup :automation_site

  setup ctx do
    ctx = Map.put(ctx, :project, create_project!(opts(ctx)))
    workflow = live!(ctx, [title("{{input.about}}"), ask(ctx)])
    # Runs wait at their card, and none of them for another one's turn.
    roomy =
      MishkaAutomation.update_workflow_settings!(workflow, %{max_parallel_runs: 100}, opts(ctx))

    Map.put(ctx, :workflow, roomy)
  end

  defp live!(ctx, steps),
    do:
      published_workflow!(
        [name: "Titles", project_id: ctx.project.id, draft: draft(steps)],
        opts(ctx)
      )

  defp draft(steps) do
    ids = Enum.map(steps, & &1["id"])

    %{
      "meta" => %{"name" => "Titles"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(id <- ids, do: %{"key" => id, "name" => id}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => Enum.zip_with(ids, Enum.drop(ids, 1), &%{"from" => &1, "to" => &2})
    }
  end

  defp title(message, more \\ %{}) do
    step = %{"id" => "title", "type" => "flow.log", "name" => "Write a title"}
    Map.merge(Map.put(step, "settings", %{"message" => message}), more)
  end

  defp ask(ctx) do
    settings = %{"prompt" => "Is it right?", "answered_by" => ["user:" <> ctx.admin.id]}
    %{"id" => "ask", "type" => "approval", "name" => "Ask an editor", "settings" => settings}
  end

  defp fails,
    do: %{
      "id" => "breaks",
      "type" => "script.lua",
      "name" => "Breaks",
      "retry" => %{"max_attempts" => 1},
      "settings" => %{"code" => "error('no')"}
    }

  defp share!(ctx, steps, more \\ %{}) do
    saved!(ctx, steps)
    assert {:ok, share} = start(ctx, more)
    share
  end

  defp saved!(ctx, steps),
    do: ctx |> workflow() |> MishkaAutomation.save_draft!(draft(steps), opts(ctx))

  defp workflow(ctx), do: Ash.get!(Workflow, ctx.workflow.id, opts(ctx))

  defp start(ctx, more \\ %{}, actor \\ nil),
    do:
      MishkaAutomation.start_share(ctx.workflow.id, Map.merge(%{share: 50}, more),
        actor: actor || ctx.admin,
        tenant: ctx.site.id
      )

  defp refused(result) do
    assert {:error, error} = result
    error |> Exception.message() |> unmarked()
  end

  # Runs to their card, until `its` of them are of the version with a share and `live` of the live one.
  defp runs!(ctx, share, its, live, about \\ "Mugs") do
    runs = until(ctx, share, its, live, about, {[], []})
    drain()
    runs
  end

  defp until(_ctx, _share, its, live, _about, {a, b}) when length(a) >= its and length(b) >= live,
    do: {a, b}

  defp until(ctx, share, its, live, about, {a, b}) do
    run = start_run!(%{workflow_id: ctx.workflow.id, input: %{"about" => about}}, opts(ctx))

    kept =
      if(run.version_id == share.version_id, do: {[run | a], b}, else: {a, [run | b]})

    until(ctx, share, its, live, about, kept)
  end

  defp answer!(ctx, runs, answer) do
    for run <- runs do
      card =
        Wait
        |> Ash.Query.filter(run_id == ^run.id and state == :open)
        |> Ash.read_one!(system(ctx))

      {:ok, _answered} = Scope.update(card, :answer, %{answer: answer}, ctx.admin)
    end

    drain()
  end

  defp wrong(note), do: %{"answer" => "rejected", "note" => note, "reason_kind" => "wrong"}

  defp looked!(ctx, share) do
    AshOban.run_trigger(share, :look)
    drain()
    Ash.get!(VersionShare, share.id, opts(ctx))
  end

  defp system(ctx), do: [tenant: ctx.site.id, authorize?: false]

  defp none_shared!(ctx),
    do: assert(%{candidate_version_id: nil, candidate_share: nil} = workflow(ctx))

  test "one run in two takes it by its own id, and a run keeps the version it began on", ctx do
    share = share!(ctx, [title("A {{input.about}}"), ask(ctx)])
    assert %{state: :running, share: 50, by_id: by, beside_id: beside} = share
    assert by == ctx.admin.id
    assert beside == ctx.workflow.live_version_id

    assert %{number: 2, candidate: true} = Ash.get!(Version, share.version_id, opts(ctx))

    {its, live} = runs!(ctx, share, 2, 2)
    for run <- its, do: assert(Share.picked?(run.id, 50))
    for run <- live, do: refute(Share.picked?(run.id, 50))

    answer!(ctx, its ++ live, %{"answer" => "approved"})

    said = for run <- its, do: Ash.load!(run, [:step_runs], opts(ctx)).step_runs
    assert [_one | _more] = said

    for steps <- said,
        do: assert(Enum.find(steps, &(&1.step_id == "title")).output["message"] == "A Mugs")

    # A try in the sandbox is of the live version.
    tries =
      for _n <- 1..6,
          do: start_run!(%{workflow_id: ctx.workflow.id, sandbox: true}, opts(ctx)).version_id

    assert Enum.uniq(tries) == [ctx.workflow.live_version_id]
  end

  test "what the runs of both came to is counted, and says no more than it can", ctx do
    share =
      share!(ctx, [
        title("A {{input.about}}", %{"checks" => [Map.put(@short, "when_fails", "note")]}),
        ask(ctx)
      ])

    assert Share.says(Share.counts(share)) == "No run of it has ended yet."
    {[one, two], live} = trimmed(runs!(ctx, share, 2, 2), 2)
    answer!(ctx, [one | live], %{"answer" => "approved"})
    answer!(ctx, [two], %{"answer" => "rejected", "note" => "Later.", "reason_kind" => "not_now"})

    assert %{its: its, live: beside} = counts = Share.counts(share)
    assert %{ended: 2, well: 1, answered: 2, approved: 1, wrong: 0, failed: 0, held: 0} = its
    assert %{ended: 2, well: 2, approved: 2} = beside
    assert unmarked(Share.says(counts)) == "2 of 4 runs so far, too few to tell."
    topics = Topics.shares(ctx.site.id)
    Enum.each(topics, &Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, &1))
    assert %{state: :running} = looked!(ctx, share)
    assert_received %{topic: topic}
    assert topic in topics

    # Nothing ended since: the pages that show it are left alone.
    assert %{state: :running} = looked!(ctx, share)
    refute_received %{topic: ^topic}

    {long, _live} = trimmed(runs!(ctx, share, 1, 0, String.duplicate("Mugs ", 8)), 1)
    answer!(ctx, long, %{"answer" => "approved"})
    assert %{its: %{ended: 3, well: 1}} = Share.counts(share)
  end

  defp trimmed({its, live}, count), do: {Enum.take(its, count), Enum.take(live, count)}

  describe "it is taken back by itself" do
    test "when people refuse two of its cards as wrong, and the runs that wait end on it", ctx do
      share = share!(ctx, [title("A {{input.about}}"), ask(ctx)])
      {[one, two, waits | _more], _live} = runs!(ctx, share, 3, 1)

      answer!(ctx, [one], wrong("It promises a discount."))
      assert %{state: :running} = looked!(ctx, share)
      answer!(ctx, [two], wrong("Not our mug."))

      assert %{state: :taken_back, by_itself: true, why: why, ended_by_id: nil} =
               looked!(ctx, share)

      assert unmarked(why) =~ "refused 2 of its cards as wrong"
      none_shared!(ctx)
      run = start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
      assert run.version_id == ctx.workflow.live_version_id

      answer!(ctx, [waits], %{"answer" => "approved"})

      assert %{state: :succeeded, version_id: version} = Ash.get!(Run, waits.id, opts(ctx))
      assert version == share.version_id
    end

    test "when a check that must hold fails in a run of it", ctx do
      hold = %{"checks" => [Map.merge(@short, %{"when_fails" => "hold"})]}

      share =
        share!(ctx, [title("A title that is far too long: {{input.about}}", hold), ask(ctx)])

      runs!(ctx, share, 1, 0)

      assert %{state: :taken_back, by_itself: true, why: why} = looked!(ctx, share)
      assert why =~ "check that must hold"
      none_shared!(ctx)
    end

    test "when a run of it fails and none of the live version did", ctx do
      share = share!(ctx, [title("{{input.about}}"), fails(), ask(ctx)])
      runs!(ctx, share, 1, 0)

      assert %{state: :taken_back, why: why} = looked!(ctx, share)
      assert why =~ "A run of it failed"
    end

    test "when it is worse and that is unlikely to be luck", ctx do
      ctx = without_card(ctx)

      share =
        share!(ctx, [
          title("A title that is far too long: {{input.about}}", %{
            "checks" => [Map.put(@short, "when_fails", "note")]
          })
        ])

      # Nothing is said before its twentieth run, however many the live version had.
      runs!(ctx, share, 19, 0)
      assert %{state: :running} = looked!(ctx, share)

      runs!(ctx, share, 1, 20)
      assert %{state: :taken_back, why: why} = looked!(ctx, share)

      assert unmarked(why) =~
               ~r/^0 of its \d+ runs went well, (\d+) of \1 of the live version's/

      assert why =~ "unlikely to be luck"
    end
  end

  test "of a hundred runs each version's are counted, and a publish makes it live", ctx do
    ctx = without_card(ctx)
    share = share!(ctx, [title("A {{input.about}}")])

    for _n <- 1..100, do: start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
    drain()

    assert %{its: its, live: beside} = counts = Share.counts(share)
    assert its.well + beside.well == 100
    assert its.ended in 30..70
    assert unmarked(Share.says(counts)) =~ "#{its.ended} of its #{its.ended} runs went well"
    assert %{state: :running} = looked!(ctx, share)

    MishkaAutomation.publish_workflow!(workflow(ctx), %{}, opts(ctx))
    assert %{version_id: id} = start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))
    assert id == share.version_id
    assert Share.counts(Ash.get!(VersionShare, share.id, opts(ctx))).its.ended == its.ended
  end

  # The same workflow without the step that asks a person: its runs end by themselves.
  defp without_card(ctx) do
    saved!(ctx, [title("{{input.about}}")])
    MishkaAutomation.publish_workflow!(workflow(ctx), %{}, opts(ctx))
    Map.put(ctx, :workflow, workflow(ctx))
  end

  test "a start reads no more without a share, and one version more when it is picked", ctx do
    begin = fn -> queries(fn -> start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx)) end) end
    begin.()
    {_run, before} = begin.()

    share = share!(ctx, [title("A {{input.about}}"), ask(ctx)])
    seen = for _n <- 1..12, do: begin.()

    for {run, tables} <- seen do
      more = if(run.version_id == share.version_id, do: 1, else: 0)
      assert length(tables) == length(before) + more
    end
  end

  test "a master shares the runs of any site and takes it back", ctx do
    master = create_user_with_permissions!(["admin:dashboard:*"])
    saved!(ctx, [title("A {{input.about}}"), ask(ctx)])
    given = %{workflow_id: ctx.workflow.id, share: 5, site_id: ctx.site.id}

    assert {:ok, %{state: :running, share: 5} = share} =
             Scope.create(VersionShare, :start, given, master, ctx.site.id)

    assert {:ok, %{state: :taken_back}} =
             Scope.update(share, :take_back, %{why: "Not now."}, master)

    none_shared!(ctx)
  end

  test "a person takes it back with a reason, once", ctx do
    share = share!(ctx, [title("A {{input.about}}"), ask(ctx)])
    assert refused(MishkaAutomation.take_share_back(share, nil, opts(ctx))) =~ "why"

    assert {:ok, %{state: :taken_back, by_itself: false, why: "Too loud."} = share} =
             MishkaAutomation.take_share_back(share, "Too loud.", opts(ctx))

    assert share.ended_by_id == ctx.admin.id
    none_shared!(ctx)
    assert {:error, _over} = MishkaAutomation.take_share_back(share, "Again.", opts(ctx))

    # The next one has a number of its own.
    assert %{version_id: id} = share!(ctx, [title("B {{input.about}}"), ask(ctx)])
    assert %{number: 3} = Ash.get!(Version, id, opts(ctx))
  end

  test "a publish of it keeps its number, and a publish of another draft ends it", ctx do
    share = share!(ctx, [title("A {{input.about}}"), ask(ctx)])

    assert %{live_version_id: live, candidate_version_id: nil} =
             MishkaAutomation.publish_workflow!(workflow(ctx), %{note: "Better."}, opts(ctx))

    assert live == share.version_id
    assert %{number: 2, candidate: false, note: "Better."} = Ash.get!(Version, live, opts(ctx))
    assert %{state: :live} = Ash.get!(VersionShare, share.id, opts(ctx))

    share = share!(ctx, [title("B {{input.about}}"), ask(ctx)])
    saved!(ctx, [title("C {{input.about}}"), ask(ctx)])
    MishkaAutomation.publish_workflow!(workflow(ctx), %{}, opts(ctx))

    assert %{state: :over, why: "Another version went live."} =
             Ash.get!(VersionShare, share.id, opts(ctx))

    assert %{live_version: %{number: 4}} = Ash.load!(workflow(ctx), [:live_version], opts(ctx))
    none_shared!(ctx)
  end

  # A publish leaves the main start's group empty in the draft, and the builder names it when it saves.
  test "a draft the builder saved takes a share, and one that starts another way does not", ctx do
    {:ok, graph} = workflow(ctx).draft |> Document.to_graph() |> Graph.builder()
    message = ["steps", Access.at(0), "settings", "message"]
    saved = graph |> Document.to_draft() |> put_in(message, "A {{input.about}}")
    assert [%{"type" => "manual", "group" => "title_group"}] = saved["triggers"]

    saved!(ctx, [ask(ctx), title("A {{input.about}}")])
    assert refused(start(ctx)) =~ "changes how a run starts"

    MishkaAutomation.save_draft!(workflow(ctx), saved, opts(ctx))
    assert {:ok, %{state: :running}} = start(ctx)
  end

  describe "what cannot take a share says why" do
    test "of the draft", ctx do
      assert refused(start(ctx)) =~ "does what the live version does"

      saved!(ctx, [title("A {{input.about}}")])
      assert refused(start(ctx)) =~ "\"Ask an editor\" would ask a person less"

      outside = %{
        "id" => "post",
        "type" => "cms.send_email",
        "name" => "Tell the list",
        "settings" => %{"to" => "a@example.com", "subject" => "News", "body" => "Mugs"}
      }

      saved!(ctx, [title("A {{input.about}}"), ask(ctx), outside])
      assert refused(start(ctx)) =~ "cannot be taken back: Tell the list"
      assert {:ok, %{acts: ["Tell the list"]}} = start(ctx, %{acts: true})
      assert refused(start(ctx, %{acts: true})) =~ "already"
    end

    test "of the person, the share and the workflow", ctx do
      saved!(ctx, [title("A {{input.about}}"), ask(ctx)])
      assert refused(start(ctx, %{share: 7})) =~ "5, 10, 25 or 50"

      editor =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      assert {:error, %Ash.Error.Forbidden{}} = start(ctx, %{}, editor)
      MishkaAutomation.pause_workflow!(workflow(ctx), %{}, opts(ctx))
      assert refused(start(ctx)) =~ "live and on"
    end
  end

  test "a quiet workflow goes on without it, a busy one does not", ctx do
    saved!(ctx, [title("A {{input.about}}"), ask(ctx)])

    assert {:ok, %{state: :passed_over, version_id: nil} = share} =
             MishkaAutomation.pass_share_over(ctx.workflow.id, %{}, opts(ctx))

    assert share.by_id == ctx.admin.id
    assert %{id: id} = Share.passed(workflow(ctx))
    assert id == share.id
    saved!(ctx, [title("B {{input.about}}"), ask(ctx)])
    assert Share.passed(workflow(ctx)) == nil

    for _n <- 1..20, do: start_run!(%{workflow_id: ctx.workflow.id}, opts(ctx))

    assert refused(MishkaAutomation.pass_share_over(ctx.workflow.id, %{}, opts(ctx))) =~
             "come often enough"
  end

  test "another site reads none of it and ends none", ctx do
    share = share!(ctx, [title("A {{input.about}}"), ask(ctx)])
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert Ash.read!(VersionShare, actor: stranger, tenant: other.id) == []

    assert {:error, _none} =
             MishkaAutomation.take_share_back(share, "Mine.", actor: stranger, tenant: other.id)
  end
end
