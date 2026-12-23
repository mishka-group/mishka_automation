# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Evals.MadeTest do
  @moduledoc """
  A suite a person makes (`MishkaAutomation.EvalSuite :make`, #329): what it takes from its subject,
  the cases it copies, who may make and remove one, and that a workflow's suite and a part's are
  never made or removed by hand.
  """

  # `plug_in/2` rebuilds a node-wide event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  require Ash.Query

  alias MishkaAutomation.{EvalCase, EvalSuite, Scope}
  alias MishkaAutomation.Test.ProbeEvals

  @evals "admin:dashboard:automation:evals"
  @knowledge "admin:dashboard:automation:knowledge"

  setup :automation_site

  setup do
    :ok = plug_in(:eval_subjects, ProbeEvals.Subjects)
    :ok = plug_in(:checks, ProbeEvals.Checks)
    on_exit(&ProbeEvals.reset/0)
  end

  defp make(ctx, person, fields) do
    fields = Map.merge(%{name: "Mine", proves: "It works.", subject: "probe.search"}, fields)
    Scope.create(EvalSuite, :make, fields, person, ctx.site.id)
  end

  defp person(ctx, permissions),
    do: create_user_with_permissions!(permissions, site_id: ctx.site.id)

  defp cases(suite) do
    EvalCase
    |> Ash.Query.filter(suite_id == ^suite.id)
    |> Ash.Query.sort(:name)
    |> Ash.read!(tenant: suite.site_id, authorize?: false)
  end

  # The way its own button asks: by the suite, not by its subject, whose suite is the part's.
  defp asked!(suite, ctx) do
    {:ok, _asked} = Scope.update(suite, :ask, ctx.admin)
    drain!()
    :ok
  end

  test "it takes its part from the subject, stops nothing and copies the cases as its own", ctx do
    from = suite!(ctx.site, "probe.search")
    example!(from, "one", input: %{"good" => true}, expect: ["probe.says"], held: true)

    {:ok, made} = make(ctx, ctx.admin, %{copy_of: from.id})

    assert %{kind: :made, part: :tools, stops: :nothing, reader_id: reader} = made
    assert reader == ctx.admin.id
    assert [%{name: "one", held: true, input: %{"good" => true}, id: id}] = cases(made)
    refute id in Enum.map(cases(from), & &1.id)

    :ok = made |> Ash.reload!(authorize?: false, tenant: ctx.site.id) |> asked!(ctx)
    assert %{state: :done, cases: 1, passing: 1} = last_run(made)
  end

  test "a suite of another subject or of another site is not copied, and nothing is made", ctx do
    other = automation_site(%{})
    once = suite!(ctx.site, "probe.once")
    there = suite!(other.site, "probe.search")

    for from <- [once, there] do
      assert {:error, %Ash.Error.Invalid{} = error} = make(ctx, ctx.admin, %{copy_of: from.id})
      assert Exception.message(error) =~ "That suite is not here"
    end
  end

  test "a workflow's steps and a subject nobody has are refused with a sentence", ctx do
    for subject <- ["workflow.steps", "nobody.has_it"] do
      assert {:error, %Ash.Error.Invalid{} = error} = make(ctx, ctx.admin, %{subject: subject})
      assert Exception.message(error) =~ "Pick what it tests."
    end
  end

  test "who may make one: Evals' write, with the part's own reading where it has one", ctx do
    write = @evals <> ":write"

    for {permissions, subject, made?} <- [
          {[write], "probe.search", true},
          {[@evals], "probe.search", false},
          {[write], "knowledge.search", false},
          {[write, @knowledge], "knowledge.search", true}
        ] do
      made = make(ctx, person(ctx, permissions), %{subject: subject})
      assert match?({:ok, _suite}, made) == made?, "#{inspect(permissions)} on #{subject}"
    end
  end

  test "one a person made is removed with its cases, a part's stays, another site's is not found",
       ctx do
    {:ok, made} = make(ctx, ctx.admin, %{})
    example!(made, "one", input: %{"good" => true}, expect: ["probe.says"])
    part = suite!(ctx.site, "probe.search")
    stranger = automation_site(%{}).admin

    assert {:error, _refused} = Scope.destroy(made, :remove, stranger)
    assert {:error, _refused} = Scope.destroy(part, :remove, ctx.admin)
    assert :ok = Scope.destroy(made, :remove, ctx.admin)
    assert cases(made) == []
  end
end
