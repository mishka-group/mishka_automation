# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsSkillPageTest do
  @moduledoc """
  The person who changes a skill (#334, #65): the page of the skill says what its draft is tried on and
  what that costs, tries it, shows the example that got worse with its answer before and now, and makes
  the draft live, by the site's owner with a reason when the examples stop it. As a site admin and as a
  master.

  The page serves `localhost`, so this module runs on its own (`MishkaAutomation.Test.KnowledgePageCase`).
  """

  use MishkaAutomation.Test.KnowledgePageCase

  import MishkaAutomation.Test.Evals, only: [tried!: 1]
  import MishkaAutomation.Test.Titles, only: [answers!: 3, ready!: 1, titles!: 4]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Scope
  alias MishkaAutomation.Test.Leaving
  alias MishkaAutomationWeb.Routes

  setup :set_req_test_to_shared

  setup ctx do
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: ctx.site.id)
    ctx = ready!(Map.put(ctx, :admin, admin))

    skill =
      %{title: "Title style", files: files("Write short titles.")}
      |> MishkaAutomation.create_skill!(opts(ctx))
      |> MishkaAutomation.skill_go_live!(1, %{}, opts(ctx))

    {_workflow, suite} = titles!(ctx, "Titles", 12, %{"skills" => ["title-style"]})

    MishkaAutomation.new_skill_version!(
      skill,
      %{files: files("Write long titles."), note: "Longer"},
      opts(ctx)
    )

    Map.merge(ctx, %{suite: suite, conn: log_in(build_conn_for_host(), admin)})
  end

  defp files(rules),
    do: [
      %{
        "path" => "SKILL.md",
        "text" => "---\nname: title-style\ndescription: A step writes a title.\n---\n#{rules}\n"
      }
    ]

  defp open(conn, tab) do
    {:ok, view, _html} = live(conn, Routes.skill_path("title-style", tab))
    settled(view)
  end

  defp settled(view) do
    for _read <- 1..3, do: render_async(view)
    view
  end

  defp press(view, testid), do: view |> element("[data-testid=#{testid}]") |> render_click()

  defp text(view, testid) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("[data-testid=#{testid}]")
    |> LazyHTML.text()
    |> unmarked()
    |> String.split()
    |> Enum.join(" ")
  end

  # The draft's rules give a long title for the mugs `numbers`.
  defp try!(view, ctx, numbers) do
    answers!(ctx, 24, fn asked ->
      asked =~ "Write long titles." and Enum.any?(numbers, &(asked =~ ~r/mug #{&1}\b/))
    end)

    press(view, "skill-examples-try")
    settled(view)
    run = tried!(ctx.suite)
    settled(view)
    run
  end

  test "one worse answer is shown before and now, and the draft goes live after a look", ctx do
    # A suite that only warns holds nothing, so the version may go live with no try as well.
    assert {:ok, _suite} = Scope.update(ctx.suite, :configure, %{stops: :nothing}, ctx.admin)
    view = open(ctx.conn, "versions")
    assert text(view, "skill-version-examples") =~ "Examples: not tried yet"

    press(view, "skill-version-go-live")
    settled(view)
    assert text(view, "skill-examples") =~ "The examples did not try this version yet"
    assert text(view, "skill-examples-line") =~ ~r/12 examples are asked.*\$\d.*at most/
    assert has_element?(view, "[data-testid=skill-live-go]:not([disabled])")
    refute has_element?(view, "[data-testid=skill-examples-unchecked]")

    try!(view, ctx, [7])
    assert text(view, "skill-examples") =~ "Look before you make it live"
    assert text(view, "skill-examples-part") =~ "11 of 12 passed"
    assert text(view, "publish-examples-worse") =~ ~r/Post 7.*Before ?Mugs ?Now ?Mugs Mugs/

    press(view, "skill-live-go")
    settled(view)
    assert text(view, "skill-live-version") =~ "2"
    assert text(view, "skill-version-examples") =~ "11 of 12 passed"
    assert text(open(ctx.conn, nil), "skill-evals") =~ "11 of 12 pass with it"
  end

  test "a drop that is no luck stops it, and the owner makes it live with a reason", ctx do
    view = open(ctx.conn, "versions")
    press(view, "skill-version-go-live")
    settled(view)
    try!(view, ctx, 1..9)
    assert has_element?(view, "[data-testid=skill-examples][data-said=stop]")
    assert has_element?(view, "[data-testid=skill-live-go][disabled]")

    press(view, "skill-examples-anyway")
    reason = "[data-testid=skill-examples-reason] form"
    refute Leaving.armed?(view)
    view |> form(reason) |> render_change(%{"form" => %{"reason" => "The rule is"}})
    Leaving.assert_close_asks(view, "skill-live-drawer")
    Leaving.leave(view, Routes.overview_path(), step: true)
    assert Leaving.asks?(view)
    render_click(view, "question_cancel", %{})
    assert has_element?(view, reason)

    view
    |> form("[data-testid=skill-examples-reason] form", %{
      "form" => %{"reason" => "The rule is 80 letters now."}
    })
    |> render_submit()

    assert text(view, "skill-examples-choice") =~ "The rule is 80 letters now."
    refute Leaving.armed?(view)
    press(view, "skill-live-go")
    settled(view)

    assert text(view, "skill-version-examples") =~
             "made it live anyway: The rule is 80 letters now."
  end

  test "a master of the site makes it live without the check", ctx do
    master = create_user_with_permissions!(["*"], site_id: nil)
    :ok = MishkaCmsCore.Accounts.AdminSite.keep(master, ctx.site.id)
    view = open(log_in(build_conn_for_host(), master), "versions")
    press(view, "skill-version-go-live")
    settled(view)
    press(view, "skill-examples-unchecked")
    press(view, "skill-live-go")
    settled(view)
    assert text(view, "skill-live-version") =~ "2"
    assert text(view, "skill-version-examples") =~ "Examples: not checked"
  end
end
