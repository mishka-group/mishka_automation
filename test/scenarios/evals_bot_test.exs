# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsBotTest do
  @moduledoc """
  A person makes a suite of one bot in New suite (#335) and writes the messages it must answer well. The bot reads each
  as a wake would, with its rules and its own tools; a tool that writes changes nothing and asks nobody. A change of
  what it thinks with, of a tool or of a rule asks the suite again; a new colour does not. Who reads no bots and
  another site have none of it.
  """
  # The stand-in provider and the plugins are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{BotDesk, Evals}

  alias MishkaAutomation.{BotItem, BotTeam, EvalSuite, Scope, Wait}
  alias MishkaAutomation.Evals.Page.{SuiteForm, WorkflowCaseForm}
  alias MishkaAutomation.Test.AI
  alias MishkaCmsCore.Runtime.Redirect

  @subject "automation.bot"
  @redirect "runtime:redirect:create"
  @rule "Name every price with its tax."

  setup :site
  setup :automation_site
  setup :desk

  setup ctx do
    without_shipped!()
    create_project!(actor: ctx.admin, tenant: ctx.site.id)
    %{bot: bot!(ctx, %{persona: "calm"})}
  end

  defp of_bot(ctx, id, person \\ nil) do
    fields = %{
      subject: @subject,
      tests: id,
      name: "The desk answers",
      proves: "It says what the notes say.",
      bar: 95,
      runs_on: :always
    }

    Scope.create(EvalSuite, :make, fields, person || ctx.admin, ctx.site.id)
  end

  defp suite_of(ctx) do
    {:ok, suite} = of_bot(ctx, ctx.bot.id)
    says = {"rule.holds", %{path: "steps.bot.output.answer.reply", texts: ["Fourteen"]}}
    input = %{"start" => %{"text" => "How long does a refund take? {{input.from}}"}}
    example!(suite, "Refunds", input: input, expect: [says])
    suite
  end

  defp asked(suite),
    do: Ash.get!(EvalSuite, suite.id, tenant: suite.site_id, authorize?: false).asked_why

  defp unasked!(suite) do
    suite
    |> Ash.Changeset.for_update(:unasked, %{}, tenant: suite.site_id, authorize?: false)
    |> Ash.update!()
  end

  test "each case is a message the bot answers with its own rules and tools, and nothing is kept",
       ctx do
    say!(ctx.bot, ctx.admin, %{text: @rule <> " {{input.text}}", kind: :rule})
    suite = suite_of(ctx)
    assert %{kind: :made, part: :bots, stops: :nothing, workflow_id: nil} = suite

    form = WorkflowCaseForm.defaults(nil, %{suite: suite, actor: ctx.admin})
    assert Enum.map(form.input_rows, & &1.name) == ["text"]
    assert form.rules == [%{"rule" => "holds", "path" => "steps.bot.output.answer.reply"}]

    for _try <- 1..3 do
      searches(ctx)
      answers(ctx, "Fourteen days.", [ctx.address])
    end

    assert %{state: :done, passing: 1, cases: 1} = try!(suite, ctx.admin)
    told = told()

    for words <- ["Answers how refunds work.", "calm", @rule, "How long does a refund take?"],
        do: assert(told =~ words)

    refute told =~ "{{input.rules}}"
    assert told =~ "Somebody writes to you. It is a question."

    kinds = BotItem |> Ash.read!(opts(ctx)) |> Enum.map(& &1.kind)
    assert kinds == [:rule]
  end

  test "a tool that writes is asked for, changes nothing and puts no card before a person", ctx do
    MishkaAutomation.give_bot_tool!(
      %{bot_id: ctx.bot.id, name: @redirect, why: "It mends old links."},
      opts(ctx)
    )

    {:ok, suite} = of_bot(ctx, ctx.bot.id)
    used = {"rule.used", %{step: "bot", tool: @redirect}}
    input = %{"start" => %{"text" => "Send /old to /new."}}
    example!(suite, "Mends a link", input: input, expect: [used])

    redirect = %{"from_path" => "/old", "to" => "/new"}

    for _try <- 1..3 do
      AI.expect_call(
        ctx.stand_in,
        {:tool_call, "runtime-redirect-create", %{"input" => redirect}}
      )

      answers(ctx, "It would go to /new.")
    end

    assert %{state: :done, passing: 1} = try!(suite, ctx.admin)
    assert Ash.read!(Redirect, opts(ctx)) == []
    assert Ash.read!(Wait, tenant: ctx.site.id, authorize?: false) == []
  end

  test "a change of the bot, of a tool or of a rule asks its suite again, a new face does not",
       ctx do
    suite = suite_of(ctx)
    other = bot!(ctx, %{name: "Another"})
    assert asked(suite) == nil

    MishkaAutomation.edit_bot!(other, %{job: "Sorts the mail."}, opts(ctx))
    MishkaAutomation.edit_bot!(ctx.bot, %{wakes_a_day: 7}, opts(ctx))
    assert asked(suite) == nil

    MishkaAutomation.edit_bot!(ctx.bot, %{words: "Never promise a date."}, opts(ctx))
    assert asked(suite) == "changes"

    unasked!(suite)
    tool = %{bot_id: ctx.bot.id, name: @redirect, why: "It mends old links."}
    MishkaAutomation.give_bot_tool!(tool, opts(ctx))
    assert asked(suite) == "changes"

    unasked!(suite)
    say!(ctx.bot, ctx.admin, %{text: @rule, kind: :rule})
    assert asked(suite) == "changes"
  end

  test "a rule of its team asks it too", ctx do
    team = team!(ctx, name: "Desk")
    member = bot!(ctx, %{name: "Member", team_id: team.id})
    {:ok, suite} = of_bot(ctx, member.id)
    example!(suite, "One", input: %{"start" => %{"text" => "Hi"}}, expect: ["rule.accepts"])

    assert %BotTeam{lead_id: lead_id} = team
    lead = Ash.get!(MishkaAutomation.Bot, lead_id, opts(ctx))
    say!(lead, ctx.admin, %{text: @rule, kind: :rule})
    assert asked(suite) == "changes"
  end

  test "an archived bot, one of another site and a reader of no bots have no suite", ctx do
    offered = &(&1 |> SuiteForm.things() |> Map.get(@subject))
    assert offered.(ctx.admin) == [{"Desk bot", ctx.bot.id}]

    evals =
      ~w(admin:dashboard:automation:evals admin:dashboard:automation:evals:write)

    assert offered.(person!(ctx, evals)) == nil
    reader = person!(ctx, ["admin:dashboard:automation:bots" | evals])
    assert offered.(reader) == offered.(ctx.admin)
    assert {:error, _refused} = of_bot(ctx, ctx.bot.id, person!(ctx, evals))

    %{site: site, admin: admin} = site(ctx)
    assert offered.(admin) == []

    fields = %{subject: @subject, tests: ctx.bot.id, name: "Theirs", proves: "Nothing.", bar: 95}
    assert {:error, refused} = Scope.create(EvalSuite, :make, fields, admin, site.id)
    assert Exception.message(refused) =~ "Pick what it is about."

    suite = suite_of(ctx)
    {:ok, _ended} = Scope.update(ctx.bot, :archive, %{archive_note: "Not needed"}, ctx.admin)
    assert offered.(ctx.admin) == []
    assert %{state: :failed, failure: "Its bot is archived."} = try!(suite, ctx.admin)
  end
end
