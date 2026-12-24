# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsSkillTest do
  @moduledoc """
  A skill's new version is tried on the examples of the workflows that use it before it goes live (#334):
  a workflow that writes a title names a skill, its twelve examples answer with the draft beside the live
  version, and going live waits for what they say. The stand-in writes a long title when it was sent the
  draft's rules and the test wants one.
  """
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  import MishkaAutomation.Test.{Evals, Titles}
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Evals.OnSkill
  alias MishkaAutomation.{EvalSuite, Scope, Skill, SkillVersion}

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    ctx = ready!(ctx)
    skill = skill!(ctx, "Write short titles.")
    {workflow, suite} = titles!(ctx, "Titles", 12, %{"skills" => ["title-style"]})
    Map.merge(ctx, %{skill: draft!(ctx, skill), workflow: workflow, suite: suite})
  end

  defp files(rules),
    do: [
      %{
        "path" => "SKILL.md",
        "text" => "---\nname: title-style\ndescription: A step writes a title.\n---\n#{rules}\n"
      }
    ]

  defp skill!(ctx, rules) do
    %{title: "Title style", files: files(rules)}
    |> MishkaAutomation.create_skill!(opts(ctx))
    |> MishkaAutomation.skill_go_live!(1, %{}, opts(ctx))
  end

  # Written over the draft that waits, which keeps its number.
  defp draft!(ctx, skill, rules \\ "Write long titles.") do
    [newest | _older] = Ash.load!(skill, :versions, authorize?: false).versions
    given = %{files: files(rules), note: "New", opened: newest.id}
    MishkaAutomation.new_skill_version!(skill, given, opts(ctx))
  end

  # The live version's twelve answers and the draft's, long for the mugs `numbers` with the new rules.
  defp try_draft!(ctx, numbers) do
    long? = fn asked ->
      asked =~ "Write long titles." and Enum.any?(numbers, &(asked =~ ~r/mug #{&1}\b/))
    end

    answers!(ctx, 24, long?)
    :ok = ctx.skill |> OnSkill.look(2) |> OnSkill.ask(ctx.skill, 2, ctx.admin)
    tried!(ctx.suite)
  end

  defp go_live(ctx, given \\ %{}, who \\ nil),
    do: Scope.update(fresh(ctx), :go_live, Map.put(given, :number, 2), who || ctx.admin)

  defp fresh(ctx), do: Ash.get!(Skill, ctx.skill.id, tenant: ctx.site.id, authorize?: false)

  defp kept(ctx, number) do
    SkillVersion
    |> Ash.Query.filter(skill_id == ^ctx.skill.id and number == ^number)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
    |> Map.fetch!(:evals)
  end

  defp said({:error, error}), do: error |> Exception.message() |> unmarked()

  test "it waits for the examples, and goes live once they answer as before", ctx do
    assert %{state: :to_try, said: :not_checked, parts: [part]} = OnSkill.look(ctx.skill, 2)
    assert part.workflow.name == "Titles"
    assert [%{name: "Write a title"}] = part.look.changed
    assert said(go_live(ctx)) =~ "did not try this version yet"

    run = try_draft!(ctx, [])
    assert %{why: "skill", state: :apart, cases: 12, passing: 12} = run
    assert %{"same" => 12} = run.report["publish"]
    assert fresh(ctx).live_version == 1

    assert %{state: :tried, said: :open} = OnSkill.look(ctx.skill, 2)
    assert {:ok, %{live_version: 2}} = go_live(ctx)

    assert %{"said" => "open", "workflows" => 1, "cases" => 12, "passing" => 12, "worse" => 0} =
             kept(ctx, 2)

    # The run that tried it is what the suite says of what is live now.
    suite =
      Ash.get!(EvalSuite, ctx.suite.id, tenant: ctx.site.id, load: :last_run, authorize?: false)

    assert suite.last_run.id == run.id
    assert OnSkill.standing(ctx.skill) == %{parts: 1, untried: 0, passing: 12, cases: 12}
  end

  test "a proven drop stops it, and only the site's owner makes it live anyway, with a reason",
       ctx do
    try_draft!(ctx, 1..9)
    assert %{said: :stop, why: [_why | _more]} = OnSkill.look(ctx.skill, 2)
    assert said(go_live(ctx, %{unchecked: true})) =~ "The examples stop it."

    writer =
      create_user_with_permissions!(["admin:dashboard:automation:library"], site_id: ctx.site.id)

    given = %{anyway: "The rule is 80 letters now."}
    assert said(go_live(ctx, given, writer)) =~ "Only the site's owner or a master"

    owner = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    assert {:ok, %{live_version: 2}} = go_live(ctx, given, owner)

    assert %{"said" => "stop", "worse" => 9, "anyway" => "The rule is 80 letters now."} =
             kept = kept(ctx, 2)

    assert kept["anyway_by"] == owner.id
  end

  test "it goes live without the check when a person says so, and the version says that", ctx do
    assert {:ok, %{live_version: 2}} = go_live(ctx, %{unchecked: true})
    assert kept(ctx, 2) == %{"said" => "not_checked", "workflows" => 1}
  end

  test "a draft written again is tried again, and a skill that is off is not checked", ctx do
    try_draft!(ctx, [])
    skill = draft!(ctx, fresh(ctx), "Write one word.")
    assert %{state: :to_try} = OnSkill.look(skill, 2)

    {:ok, off} = Scope.update(fresh(ctx), :turn_off, %{off_reason: "Old rules"}, ctx.admin)
    assert %{state: :off, said: :not_checked} = OnSkill.look(off, 2)
  end

  test "a skill no workflow with an example uses goes live at once", ctx do
    files = [
      %{"path" => "SKILL.md", "text" => "---\nname: tone\ndescription: Any reply.\n---\nBe kind."}
    ]

    skill = MishkaAutomation.create_skill!(%{title: "Tone", files: files}, opts(ctx))
    assert %{state: :none, said: :open} = OnSkill.look(skill, 1)
    assert %{live_version: 1} = MishkaAutomation.skill_go_live!(skill, 1, %{}, opts(ctx))
  end
end
