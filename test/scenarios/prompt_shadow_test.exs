# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.PromptShadowTest do
  @moduledoc """
  A changed prompt answers beside the live one (#339): a workflow writes a brief, then a title of at most
  twenty letters, then a line of its log. Each run of the live version is followed by one call of the
  draft's step, with the brief that run had; the run itself never sees it. The model is the stand-in.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}
  import MishkaAutomation.Test.Knowledge, only: [memory!: 1, share_request: 1]
  import MishkaAutomation.Test.Titles, only: [ready!: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Evals.Month
  alias MishkaAutomation.Learning.{Lessons, Prompts, Rewrite, Shadow}

  alias MishkaAutomation.{
    KnowledgeNote,
    PromptShadow,
    PromptShadowAnswer,
    Scope,
    StepRun,
    Workflow
  }

  alias MishkaAutomation.Test.AI

  @live "A short title of: {{steps.brief.output.text}}"
  @loose "Write freely of: {{steps.brief.output.text}}"
  @short %{
    "check" => "rule.length",
    "options" => %{"path" => "output.text", "most" => 20},
    "when_fails" => "note"
  }

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    ctx = ready!(ctx)
    given = [name: "Titles", project_id: ctx.project.id, draft: draft(@live)]
    Map.put(ctx, :workflow, published_workflow!(given, opts(ctx)))
  end

  defp draft(prompt, checks \\ [@short]) do
    ask = fn id, prompt, more ->
      Map.merge(
        %{
          "id" => id,
          "group" => id,
          "type" => "ai.generate",
          "name" => "The #{id}",
          "retry" => %{"max_attempts" => 1},
          "settings" => %{"job" => "default", "prompt" => prompt}
        },
        more
      )
    end

    %{
      "meta" => %{"name" => "Titles"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => for(key <- ~w(brief title tell), do: %{"key" => key, "name" => key}),
      "steps" => [
        ask.("brief", "A brief about {{input.about}}", %{}),
        ask.("title", prompt, %{"checks" => checks}),
        %{
          "id" => "tell",
          "group" => "tell",
          "type" => "flow.log",
          "name" => "Tell",
          "settings" => %{"message" => "{{steps.title.output.text}}"}
        }
      ],
      "pipes" => [%{"from" => "brief", "to" => "title"}, %{"from" => "title", "to" => "tell"}]
    }
  end

  # The brief names the mug; the live words give a short title, the loose ones a long one for `long`.
  defp answers!(ctx, count, long \\ 1..200) do
    for _call <- 1..count//1 do
      AI.expect_call(ctx.stand_in, {:by, &answer(JSON.encode!(&1), long)})
    end
  end

  defp answer(asked, long) do
    text =
      cond do
        asked =~ "A brief about" -> "a blue " <> hd(Regex.run(~r/mug \d+/, asked))
        asked =~ "Write freely" and Enum.any?(long, &(asked =~ ~r/mug #{&1}\b/)) -> long_title()
        true -> "Blue mugs"
      end

    {:text, text, usage: %{in: 100, out: 20}}
  end

  defp long_title, do: String.duplicate("Mugs ", 8)

  defp saved!(ctx, draft) do
    Workflow
    |> Ash.get!(ctx.workflow.id, opts(ctx))
    |> MishkaAutomation.save_draft!(draft, opts(ctx))
  end

  defp start(ctx, more \\ %{}, actor \\ nil),
    do:
      MishkaAutomation.start_shadow(ctx.workflow.id, "title", more,
        actor: actor || ctx.admin,
        tenant: ctx.site.id
      )

  # `count` runs of the live version to their end, each two calls of the model.
  defp live_runs!(ctx, numbers) do
    answers!(ctx, 2 * Enum.count(numbers))

    runs =
      for n <- numbers,
          do:
            start_run!(
              %{workflow_id: ctx.workflow.id, input: %{"about" => "mug #{n}"}},
              opts(ctx)
            )

    drain()

    for run <- runs,
        do: assert(%{state: :succeeded} = MishkaAutomation.get_run!(run.id, opts(ctx)))

    runs
  end

  defp refused(result) do
    assert {:error, error} = result
    Exception.message(error)
  end

  test "the draft takes a share of the runs after its shadow, or once a person goes on without one",
       ctx do
    saved!(ctx, draft(@loose))
    share = &MishkaAutomation.start_share(ctx.workflow.id, Map.put(&1, :share, 5), opts(ctx))

    assert {:error, error} = share.(%{})
    assert Exception.message(error) =~ "did not run in shadow yet"

    assert {:ok, %{state: :running} = taken} = share.(%{unshadowed: true})

    # The draft after it has the number after the one the share took.
    MishkaAutomation.take_share_back!(taken, "Too long.", opts(ctx))
    saved!(ctx, draft(@loose <> " Be brief."))
    assert {:ok, %{number: 3}} = start(ctx)
  end

  test "the draft answers beside the runs that come, and the runs never see it", ctx do
    live_runs!(ctx, [1])
    saved!(ctx, draft(@loose))
    left = Month.left(ctx.site.id)

    assert {:ok, %{number: 2, state: :running, step_name: "The title"} = shadow} =
             start(ctx, %{wanted: 3})

    assert Shadow.says(Ash.load!(shadow, [:asked, :compared], opts(ctx))) =~
             "waits for the next run"

    # A run from before it began is not asked beside.
    assert %{asked: 0} = shadowed!(shadow)

    [run | _other] = live_runs!(ctx, [2, 3])
    answers!(ctx, 2)
    shadow = shadowed!(shadow)

    assert %{asked: 2, compared: 2, live_passed: 2, draft_passed: 0, worse: 2, state: :running} =
             shadow

    assert Decimal.gt?(shadow.cost, 0)
    assert Decimal.lt?(Month.left(ctx.site.id), left)

    # It asked the title of the brief that run had, and the run is as it was.
    titles =
      StepRun
      |> Ash.read!(opts(ctx))
      |> Enum.filter(&(&1.run_id == run.id))

    assert Enum.map(Enum.sort_by(titles, & &1.inserted_at, DateTime), & &1.step_id) ==
             ~w(brief title tell)

    assert Enum.find(titles, &(&1.step_id == "title")).output["text"] == "Blue mugs"

    # A look with nothing new asks nothing; the third run ends it.
    assert %{asked: 2, state: :running} = shadowed!(shadow)
    live_runs!(ctx, [4, 5])
    answers!(ctx, 1)
    shadow = shadowed!(shadow)
    assert %{asked: 3, state: :done, why: nil, finished_at: %DateTime{}} = shadow

    assert unmarked(Shadow.says(shadow)) =~
             "In 3 runs, v2 passed the checks in 0 and the live version in 3."

    assert Shadow.ready(ctx.admin) == []

    assert [found | _more] = Ash.read!(PromptShadowAnswer, opts(ctx)) |> Enum.map(& &1.found)
    assert [said] = found
    assert said =~ "20"
  end

  test "what cannot run in shadow says why, and starts nothing", ctx do
    assert refused(start(ctx)) =~ "what the live version asks it"

    viewer =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    saved!(ctx, draft(@loose))
    assert {:error, %Ash.Error.Forbidden{}} = start(ctx, %{}, viewer)
    assert {:ok, _shadow} = start(ctx)
    assert refused(start(ctx)) =~ "in shadow already"

    unchecked =
      published_workflow!(
        [name: "Unchecked", project_id: ctx.project.id, draft: draft(@live, [])],
        opts(ctx)
      )

    ctx = Map.put(ctx, :workflow, unchecked)
    saved!(ctx, draft(@loose, []))
    assert refused(start(ctx)) =~ "has no check"
  end

  test "it stops by itself when its words change or another version goes live, and at a person's word",
       ctx do
    saved!(ctx, draft(@loose))
    {:ok, shadow} = start(ctx)
    saved!(ctx, draft(@loose <> "!"))
    assert %{state: :stopped, why: why} = shadowed!(shadow)
    assert why =~ "changed since it began"

    {:ok, shadow} = start(ctx)

    Workflow
    |> Ash.get!(ctx.workflow.id, opts(ctx))
    |> MishkaAutomation.publish_workflow!(%{unchecked: true}, opts(ctx))

    assert %{state: :stopped, why: "Another version went live."} = shadowed!(shadow)

    saved!(ctx, draft(@live))
    {:ok, shadow} = start(ctx)

    assert {:ok, %{state: :stopped, why: nil}} =
             MishkaAutomation.stop_shadow(shadow, %{}, opts(ctx))

    assert {:error, _ended} = MishkaAutomation.stop_shadow(shadow, %{}, opts(ctx))
    assert {:ok, _again} = start(ctx)
  end

  test "a lesson goes from its approval to the live prompt, and nothing goes live by itself",
       ctx do
    suite = workflow_suite!(ctx.workflow, ctx.admin, tries: 1, bar: 90)

    # A publish needs six that can be compared.
    for n <- 1..6 do
      example!(suite, "Post #{n}",
        input: %{"start" => %{"about" => "mug #{n}"}},
        expect: [
          {"rule.length", %{path: "steps.title.output.text", unit: "letters", most: 20},
           must: true}
        ]
      )
    end

    {:ok, offer} = Rewrite.offer(approved_lesson!(ctx).id, ctx.admin)
    {:ok, workflow} = Rewrite.save(offer, offer.instructions, ctx.admin)
    assert %{number: 2, state: :draft, change: change} = newest(ctx)
    assert change.lines == [ins: "Name the colour."]

    answers!(ctx, 24)
    {:ok, _asked} = Scope.update(suite, :ask, %{draft: true}, ctx.admin)
    tried!(suite)
    assert %{state: :draft, evals: %{"passing" => 6}} = newest(ctx)

    {:ok, shadow} = start(ctx, %{wanted: 1})
    assert %{state: :shadow} = newest(ctx)
    live_runs!(ctx, [1])
    answers!(ctx, 1)
    assert %{state: :done, compared: 1, worse: 0} = shadowed!(shadow)
    assert %{number: 2, state: :draft} = newest(ctx)

    # It waits for a person until it is live, or is written anew.
    %{id: ended} = shadow
    assert [%{id: ^ended}] = Shadow.ready(ctx.admin)

    reads =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    assert Shadow.ready(reads) == []
    seat = %{project_id: ctx.project.id, user_id: reads.id, role: :viewer}
    MishkaAutomation.add_member!(seat, opts(ctx))
    assert [%{id: ^ended}] = Shadow.ready(reads)

    MishkaAutomation.publish_workflow!(workflow, %{}, opts(ctx))
    assert Shadow.ready(ctx.admin) == []
    assert %{number: 2, state: :live, shadow: %{compared: 1}} = newest(ctx)
  end

  defp newest(ctx) do
    {[newest | _older], _more?} =
      Workflow
      |> Ash.get!(ctx.workflow.id, [load: [:live_version]] ++ opts(ctx))
      |> Prompts.versions("title", 5)

    newest
  end

  defp approved_lesson!(ctx) do
    note =
      KnowledgeNote
      |> Ash.Changeset.for_create(
        :learn,
        %{
          memory_id: memory!(ctx.site).id,
          workflow_id: ctx.workflow.id,
          title: "Name the colour",
          text: "Name the colour.",
          source: "From 2 answers people refused or sent back",
          about_workflow_id: ctx.workflow.id,
          about_step_id: "title",
          about_ask_id: "ask"
        },
        tenant: ctx.site.id,
        authorize?: false
      )
      |> Ash.create!()

    {:ok, _approved} = Lessons.approve(share_request(note).id, "site", ctx.admin)
    note
  end

  test "another site reads none of it", ctx do
    saved!(ctx, draft(@loose))
    {:ok, _shadow} = start(ctx)
    other = create_site!()
    stranger = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: other.id)
    assert Ash.read!(PromptShadow, actor: stranger, tenant: other.id) == []
    assert {:error, %Ash.Error.Forbidden{}} = start(ctx, %{}, stranger)
  end
end
