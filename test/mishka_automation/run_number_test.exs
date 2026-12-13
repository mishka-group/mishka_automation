# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.RunNumberTest do
  @moduledoc """
  Every page names a run by its number in its site and says its state in #29's words: each site
  counts its own runs from 1, a run's shown state follows its state (a sandbox run that ended well
  reads `sandbox`), and who started it reads as one phrase.
  """
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Run
  alias MishkaAutomationWeb.Decisions.Parts
  alias MishkaAutomationWeb.Run.Words
  alias MishkaAutomationWeb.Workflow.Tabs.Trust

  @draft %{
    "meta" => %{"name" => "Digest"},
    "triggers" => [%{"type" => "manual"}],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "main",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }
    ],
    "groups" => [%{"key" => "main", "name" => "Main"}]
  }

  defp site_with_workflow do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = create_project!(%{name: "Ops"}, actor: admin, tenant: site.id)

    workflow =
      create_workflow!(%{project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    %{site: site, admin: admin, workflow: workflow}
  end

  defp start!(%{site: site, admin: admin, workflow: workflow}, actor \\ nil) do
    start_run!(%{workflow_id: workflow.id, sandbox: true},
      actor: actor || admin,
      tenant: site.id
    )
  end

  test "each site counts its own runs from 1" do
    one = site_with_workflow()
    two = site_with_workflow()

    assert [1, 2, 3] = for(_ <- 1..3, do: start!(one).number)
    assert [1, 2] = for(_ <- 1..2, do: start!(two).number)
  end

  test "two runs of a site never share a number" do
    ctx = site_with_workflow()
    run = start!(ctx)

    assert_raise Ash.Error.Invalid, fn ->
      Ash.Seed.seed!(
        Run,
        %{site_id: ctx.site.id, workflow_id: ctx.workflow.id, number: run.number},
        tenant: ctx.site.id
      )
    end
  end

  test "the shown state follows the state and the run's open wait, as #29 lists it" do
    ctx = site_with_workflow()
    opts = [tenant: ctx.site.id]

    shown = fn changes, waits ->
      run =
        Ash.Seed.seed!(
          Run,
          Map.merge(
            %{
              site_id: ctx.site.id,
              workflow_id: ctx.workflow.id,
              number: System.unique_integer([:positive])
            },
            changes
          ),
          opts
        )

      for {kind, state} <- waits do
        Ash.Seed.seed!(
          MishkaAutomation.Wait,
          %{
            site_id: ctx.site.id,
            run_id: run.id,
            step_id: "fetch",
            visit: 1,
            kind: kind,
            state: state
          },
          opts
        )
      end

      run
      |> Ash.load!(:shown_state, Keyword.put(opts, :authorize?, false))
      |> Map.fetch!(:shown_state)
    end

    assert shown.(%{state: :queued}, []) == :run
    assert shown.(%{state: :running, sandbox: true}, []) == :run
    assert shown.(%{state: :waiting}, decision: :open) == :wait
    assert shown.(%{state: :waiting}, decision: :open, timer: :open) == :wait
    assert shown.(%{state: :waiting}, timer: :open, decision: :answered) == :timer
    assert shown.(%{state: :waiting}, []) == :run
    assert shown.(%{state: :failed, sandbox: true}, []) == :fail
    assert shown.(%{state: :cancelled}, []) == :stopped
    assert shown.(%{state: :succeeded, sandbox: true, asked: true}, []) == :sandbox
    assert shown.(%{state: :succeeded, asked: true}, []) == :asked
    assert shown.(%{state: :succeeded}, []) == :ok
  end

  test "who started a run reads as one phrase, \"you\" for the reader's own" do
    ctx = site_with_workflow()
    run = start!(ctx)
    other = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)

    mine = Ash.load!(run, :started_by_text, actor: ctx.admin, tenant: ctx.site.id)
    theirs = Ash.load!(run, :started_by_text, actor: other, tenant: ctx.site.id)

    assert unmarked(mine.started_by_text) == "you, by hand"

    assert unmarked(theirs.started_by_text) ==
             "#{MishkaAutomation.People.display(ctx.admin.email)}, by hand"
  end

  test "a moment reads as today, yesterday or its date, with its time" do
    now = ~U[2026-12-07 10:00:00Z]

    assert unmarked(Words.day_at(~U[2026-12-07 09:41:00Z], now)) == "today at 09:41"
    assert unmarked(Words.day_at(~U[2026-12-06 18:02:00Z], now)) == "yesterday at 18:02"
    assert unmarked(Words.day_at(~U[2026-10-02 07:15:00Z], now)) == "2 Oct at 07:15"

    assert unmarked(Words.day_at(~U[2026-12-06 20:41:00Z], now, "Asia/Kolkata")) ==
             "today at 02:11"

    assert unmarked(Words.day_at(~U[2026-12-07 09:41:00Z], now, "Nowhere/Else")) ==
             "today at 09:41"

    assert unmarked(Words.clock(~U[2026-12-07 09:41:00Z], now)) == "09:41"
    assert unmarked(Words.clock(~U[2026-12-06 18:02:00Z], now)) == "yesterday at 18:02"
    assert unmarked(Words.day(~U[2026-12-07 09:41:00Z], now)) == "today 09:41"
    assert unmarked(Words.day(~U[2026-12-06 18:02:00Z], now)) == "yesterday 18:02"
    assert unmarked(Words.day(~U[2026-10-21 07:15:00Z], now)) == "21 Oct"
  end

  test "a waiting row says how long it has waited in minutes" do
    since = DateTime.add(DateTime.utc_now(), -6 * 60 - 20, :second)

    assert unmarked(
             MishkaAutomationWeb.Templates.RunRows.time(%{shown_state: :wait, updated_at: since})
           ) ==
             "waits 6 min"
  end

  test "a stopped run names who stopped it by their account's name, else their address's" do
    named = %{email: "lena.fischer@site.test", name: "Lena F."}
    unnamed = %{email: "jonas.berg@site.test", name: nil}

    assert unmarked(MishkaAutomationWeb.Run.Parts.stopped_why(%{stopped_by: named}, %{id: "me"})) ==
             "Stopped by Lena F."

    assert unmarked(
             MishkaAutomationWeb.Run.Parts.stopped_why(%{stopped_by: unnamed}, %{id: "me"})
           ) ==
             "Stopped by Jonas Berg"
  end

  test "a card says how long is left and what a yes leads to" do
    now = ~U[2026-12-07 10:00:00Z]

    assert unmarked(Parts.left(~U[2026-12-07 10:00:45Z], now)) == "45 s"
    assert unmarked(Parts.left(~U[2026-12-07 10:52:50Z], now)) == "52 min"
    assert unmarked(Parts.left(~U[2026-12-07 12:10:00Z], now)) == "2 h 10 min"
    assert unmarked(Parts.left(~U[2026-12-10 10:00:00Z], now)) == "3 days"
    assert unmarked(Parts.left(~U[2026-12-07 09:00:00Z], now)) == "0 s"

    public = %{
      "next" => [
        %{"text" => "Draft", "effect" => "own"},
        %{"text" => "Publish it", "effect" => "public"}
      ]
    }

    assert unmarked(Parts.risk(public)) == ~s(If you approve, "Publish it" makes it public.)
    assert Parts.risk(%{"next" => [%{"text" => "Note", "effect" => "own"}]}) == nil
    assert Parts.risk(nil) == nil
  end

  test "a level history entry names who made, raised, refused, lowered or dropped it" do
    made = %{from: nil, level: 2, reason: nil, by_text: "Owen Ward"}
    raised = %{from: 1, level: 2, reason: nil, by_text: "Alex Brandt", evidence: %{"clean" => 34}}

    refused = %{
      kind: :refused,
      from: 2,
      level: 3,
      reason: "No tested undo",
      by_text: "Alex Brandt"
    }

    lowered = %{from: 2, level: 1, reason: "Three runs failed", by_text: "Jonas Weber"}
    dropped = %{from: 3, level: 2, by_id: nil, reason: "By itself: the raise ended on 9 Dec."}

    assert unmarked(Trust.entry_note(made)) == "By Owen Ward"
    assert unmarked(Trust.entry_note(raised)) == "Approved by Alex Brandt after 34 clean runs"
    assert unmarked(Trust.entry_note(Map.delete(raised, :evidence))) == "Approved by Alex Brandt"
    assert unmarked(Trust.entry_note(refused)) == "Refused by Alex Brandt: No tested undo"
    assert unmarked(Trust.entry_title(refused)) == "Asked for level 3, refused"
    assert unmarked(Trust.entry_note(lowered)) == "Three runs failed · Jonas Weber"
    assert unmarked(Trust.entry_note(dropped)) =~ "By itself"
  end

  test "the run's words: its number, state, progress and duration" do
    assert unmarked(Words.number(%{number: 48_214})) == "#48,214"
    assert unmarked(Words.number(%{number: 7})) == "#7"
    assert unmarked(Words.state(:asked)) == "Finished, asked a person"
    assert unmarked(Words.state(:timer)) == "Running"

    assert unmarked(Words.progress(%{shown_state: :ok})) == "ran to the end"

    assert unmarked(Words.progress(%{shown_state: :wait, current_step_name: "Ask"})) ==
             ~s(waits at "Ask")

    assert unmarked(Words.progress(%{shown_state: :timer, current_step_name: "Pause"})) ==
             ~s(waits at "Pause" until its time)

    assert unmarked(Words.progress(%{shown_state: :fail, current_step_name: "Fetch"})) ==
             ~s(failed at "Fetch")

    start = ~U[2026-12-02 10:00:00Z]

    assert unmarked(Words.duration(%{inserted_at: start, finished_at: ~U[2026-12-02 10:01:05Z]})) ==
             "1m 5s"

    assert unmarked(
             Words.duration(%{
               inserted_at: start,
               finished_at: DateTime.add(start, 246, :millisecond)
             })
           ) ==
             "246 ms"

    assert unmarked(Words.duration(%{inserted_at: start, finished_at: ~U[2026-12-02 12:30:00Z]})) ==
             "2h 30m"
  end
end
