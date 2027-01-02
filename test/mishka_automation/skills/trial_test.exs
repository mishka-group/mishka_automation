# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.TrialTest do
  @moduledoc """
  "Test it on a draft" on the page of one skill (#65, `MishkaAutomation.Skills.Trial`), against the
  stand-in provider: a pasted text or a step that ran, answered with one version of the skill and,
  beside it, with another one or none. Both are counted in the site's spend and no run is kept. A
  budget, a refusal or a site with no model says so in the drawer or the form. A master tries a
  site's on that site, and a global one on the site they pick.
  """
  # The stand-in's provider kind is a plugin on a global event; serve_localhost!/1 caches the site.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.Spend, only: [budget!: 2]
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]

  alias MishkaAutomation.{Run, Skill, SkillUse, Usage}
  alias MishkaAutomation.Skills.{Page, Trial}
  alias MishkaAutomation.Test.AI
  alias MishkaAutomationWeb.Library.SkillParts
  alias MishkaAutomationWeb.Routes

  setup :serve_localhost!
  setup :automation_site

  setup ctx do
    stand_in = AI.stand_in!()
    prices = Map.new(["stand-in-small", "stand-in-large"], &{&1, {1, 5}})
    %{models: models} = AI.provider!(stand_in, [prices: prices] ++ opts(ctx))
    master = create_user_with_permissions!(["*"])

    %{
      stand_in: stand_in,
      models: models,
      master: master,
      conn: log_in(build_conn_for_host(), ctx.admin),
      master_conn: log_in(build_conn_for_host(), master)
    }
  end

  defp files(rules) do
    [
      %{
        path: "SKILL.md",
        text:
          "---\nname: house-style\ndescription: A post.\n---\n#{rules}\nRead examples/good.md first."
      },
      %{path: "examples/good.md", text: "Tea is hot."}
    ]
  end

  # A live version and a draft that waits.
  defp skill!(ctx) do
    skill =
      %{title: "House style", files: files("Rule one.")}
      |> MishkaAutomation.create_skill!(opts(ctx))
      |> MishkaAutomation.skill_go_live!(1, %{unchecked: true}, opts(ctx))

    MishkaAutomation.new_skill_version!(skill, %{files: files("Rule two.")}, opts(ctx))
  end

  defp read(ctx) do
    {:ok, skill} = Page.read("house-style", ctx.admin)
    skill
  end

  defp work(ctx, more) do
    Map.merge(
      %{
        site_id: ctx.site.id,
        version: 2,
        beside: 1,
        model_id: nil,
        asked: "Make it short.",
        text: "A long text about tea.",
        step_run_id: nil
      },
      more
    )
  end

  # Each of the two calls is answered by the version its prompt holds.
  defp by_version(ctx) do
    for _call <- 1..2 do
      AI.expect_call(
        ctx.stand_in,
        {:by, fn body -> {:text, "Said with #{rule(body)}.", usage: %{in: 100, out: 20}} end}
      )
    end
  end

  defp rule(body) do
    system = inspect(body["system"])

    cond do
      system =~ "Rule one." -> "one"
      system =~ "Rule two." -> "two"
      true -> "none"
    end
  end

  defp usages(ctx), do: Ash.read!(Usage, tenant: ctx.site.id, authorize?: false)
  defp kept(ctx, resource), do: Ash.read!(resource, tenant: ctx.site.id, authorize?: false)

  defp open(conn, site_id \\ nil) do
    {:ok, view, _html} = live(conn, Routes.skill_path("house-style", nil, site_id))
    render_async(view)
    view |> element("[data-testid=skill-test]") |> render_click()
    view
  end

  defp run(view, typed) do
    view |> form("#skill-trial-1-form") |> render_submit(%{"form" => typed})
    render_async(view)
    view
  end

  defp said(view, testid),
    do: view |> element("[data-testid=#{testid}]") |> render() |> unmarked()

  test "answers with the draft and with the live version, counted and with no run", ctx do
    skill!(ctx)
    by_version(ctx)

    assert {:ok, %{text: "A long text about tea.", sides: [draft, live]}} =
             Trial.run(read(ctx), work(ctx, %{}), ctx.admin)

    assert %{version: 2, text: "Said with two.", tokens: 120, error: nil, files: []} = draft
    assert %{version: 1, text: "Said with one.", model: "stand-in-small"} = live
    assert_in_delta draft.cost, 0.0002, 0.000001

    for _call <- 1..2 do
      %{body: body} = AI.assert_asked(ctx.stand_in)
      assert inspect(body["messages"]) =~ "Make it short."
      assert inspect(body["messages"]) =~ ~r/<<<text-[0-9a-f]+/
    end

    assert [%{run_id: nil}, %{run_id: nil}] = usages(ctx)
    assert kept(ctx, Run) == [] and kept(ctx, SkillUse) == []
  end

  test "says what the model read of the skill, and one that is off is tried all the same", ctx do
    skill = skill!(ctx)
    MishkaAutomation.turn_skill_off!(skill, "Out of date", opts(ctx))

    answer = fn
      %{"messages" => [_asked]} = body ->
        if rule(body) == "none",
          do: {:text, "Plain."},
          else:
            {:tool_call, "read_skill_file",
             %{"skill" => "house-style", "path" => "examples/good.md"}}

      _after_the_file ->
        {:text, "Like the example."}
    end

    for _call <- 1..3, do: AI.expect_call(ctx.stand_in, {:by, answer})

    assert {:ok, %{sides: [with_it, without]}} =
             Trial.run(read(ctx), work(ctx, %{beside: nil}), ctx.admin)

    assert %{text: "Like the example.", files: ["house-style/examples/good.md"]} = with_it
    assert %{version: nil, text: "Plain.", files: []} = without
  end

  test "asks again what a step was asked in its run, its data still data", ctx do
    skill!(ctx)

    draft = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "Desk"}],
      "steps" => [
        %{
          "id" => "write",
          "group" => "g",
          "type" => "ai.generate",
          "name" => "Write the post",
          "settings" => %{
            "instructions" => "You write posts.",
            "prompt" => "Write about {{input.topic}}"
          }
        }
      ]
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    AI.expect_call(ctx.stand_in, {:text, "Tea."})
    start_run!(%{workflow_id: workflow.id, input: %{"topic" => "{{input.asked}} tea"}}, opts(ctx))
    drain()
    AI.assert_asked(ctx.stand_in)

    assert %{steps: [{label, step_run_id}], models: [_one | _more]} =
             Trial.offers(ctx.site.id, ctx.admin)

    assert unmarked(label) == "Write the post · Desk · run 1"

    by_version(ctx)
    work = work(ctx, %{step_run_id: step_run_id, text: nil, asked: nil})
    assert {:ok, %{text: text, sides: [_two, _one]}} = Trial.run(read(ctx), work, ctx.admin)
    assert text =~ "{{input.asked}} tea"

    %{body: body} = AI.assert_asked(ctx.stand_in)
    assert inspect(body["system"]) =~ "You write posts."
    assert inspect(body["messages"]) =~ "Write about {{input.asked}} tea"

    other = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert Trial.offers(other.id, admin) == %{models: [], steps: []}

    assert {:error, gone} =
             Trial.run(read(ctx), %{work | step_run_id: Ash.UUID.generate()}, ctx.admin)

    assert unmarked(gone) =~ "its run is gone"
  end

  test "a refusal is said on its side, and a budget holds both before the provider", ctx do
    skill!(ctx)

    # The job has a fallback, so the refused one is asked of two models.
    for _call <- 1..3 do
      AI.expect_call(
        ctx.stand_in,
        {:by, fn body -> if rule(body) == "two", do: :refusal, else: {:text, "Fine."} end}
      )
    end

    assert {:ok, %{sides: [refused, fine]}} = Trial.run(read(ctx), work(ctx, %{}), ctx.admin)
    assert unmarked(refused.error) =~ "refused to answer"
    assert %{text: "Fine.", error: nil} = fine
    for _call <- 1..3, do: AI.assert_asked(ctx.stand_in)

    budget!(ctx.site, cap: "0.000001")
    assert {:ok, %{sides: sides}} = Trial.run(read(ctx), work(ctx, %{}), ctx.admin)
    assert Enum.all?(sides, &(is_nil(&1.text) and is_binary(&1.error)))
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "the page shows both answers and their cost, for a site admin and a master", ctx do
    skill!(ctx)

    for {conn, site_id} <- [{ctx.conn, nil}, {ctx.master_conn, ctx.site.id}] do
      by_version(ctx)
      view = conn |> open(site_id) |> run(%{"text" => "A long text about tea."})
      assert said(view, "skill-trial") =~ "With version 2"
      assert said(view, "skill-trial") =~ "A long text about tea."

      assert has_element?(
               view,
               "[data-testid=skill-trial-side][data-version='2']",
               "Said with two."
             )

      assert has_element?(
               view,
               "[data-testid=skill-trial-side][data-version='1']",
               "Said with one."
             )

      assert said(view, "skill-trial-cost") =~ "The test cost $0.0004"

      # Each answer says its model, its time and its own cost.
      for version <- [1, 2] do
        side = "[data-testid=skill-trial-side][data-version='#{version}'] "
        assert has_element?(view, side <> "[data-testid=skill-trial-by-model]", "stand-in-")
        assert has_element?(view, side <> "[data-testid=skill-trial-by-time]", ~r/\d\d:\d\d/)
        assert has_element?(view, side <> "[data-testid=skill-trial-by-cost]", "$0.0002")
      end
    end
  end

  test "a test whose model has no known price says so, never that it cost nothing" do
    side = %{
      version: nil,
      text: "Said.",
      error: nil,
      model: "local",
      tokens: 12,
      cost: nil,
      unpriced: 1,
      files: [],
      wrote: nil
    }

    said =
      (&SkillParts.trial/1)
      |> render_component(
        tried: %{sides: [side, %{side | version: 2}], text: "Tea.", site_id: nil}
      )
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[data-testid=skill-trial-cost]")
      |> LazyHTML.text()
      |> unmarked()

    assert said =~ "The test has no known price"
    refute said =~ "no price"
  end

  test "the form asks for a text, two that differ, and a site with a model", ctx do
    skill!(ctx)
    view = open(ctx.conn)

    html = view |> form("#skill-trial-1-form") |> render_submit(%{"form" => %{"text" => ""}})
    assert unmarked(html) =~ "Paste a text to try it on."

    html =
      view
      |> form("#skill-trial-1-form")
      |> render_submit(%{"form" => %{"text" => "Tea.", "version" => "1", "beside" => "1"}})

    assert unmarked(html) =~ "Pick another one than the version you try."
    refute_received {:ai_stand_in, _port, _seen}
  end

  test "a master on All sites tries a global one on the site they pick", ctx do
    skill =
      Skill
      |> Ash.Changeset.for_create(
        :master_create,
        %{title: "House style", files: files("Rule one.")},
        actor: ctx.master
      )
      |> Ash.create!()

    skill
    |> Ash.Changeset.for_update(:master_go_live, %{number: 1, unchecked: true}, actor: ctx.master)
    |> Ash.update!()

    view = open(ctx.master_conn)

    html = view |> form("#skill-trial-1-form") |> render_submit(%{"form" => %{"text" => "Tea."}})
    assert unmarked(html) =~ "Pick the site whose model answers."

    view
    |> element("#search-select-skill-trial-1-site_id")
    |> render_hook("relation_select", %{
      "field" => "site_id",
      "id" => ctx.site.id,
      "label" => ctx.site.name
    })

    by_version(ctx)
    run(view, %{"text" => "Tea."})
    assert said(view, "skill-trial") =~ "Without the skill"
    assert [_with, _without] = usages(ctx)
  end

  test "who may not write skills is not offered it", ctx do
    skill!(ctx)
    conn = narrow_conn(ctx.site, ["admin:dashboard:automation:workflow"])
    {:ok, view, _html} = live(conn, Routes.skill_path("house-style"))
    refute has_element?(view, "[data-testid=skill-test]")
    render_click(view, "test", %{})
    refute has_element?(view, "#skill-trial-1-form")
  end
end
