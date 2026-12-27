# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsPublishTest do
  @moduledoc """
  A prompt is changed and published (#332), on a workflow that writes a title: its twelve examples are
  asked on the draft and put beside the live version's answers. One that must pass gets worse, so the
  publish stops; the prompt is mended, only the examples of the changed step are asked again, and it goes
  live. The model is the stand-in, answered by the prompt it was sent.
  """
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.{Evals, Factory}
  import MishkaAutomation.Test.Spend, only: [budget!: 2, usage!: 2]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.{EvalRun, Scope, Version, Workflow}
  alias MishkaAutomation.Evals.{Publish, Safety}
  alias MishkaAutomation.Test.{AI, UrlToDraft}
  alias MishkaCmsCore.Activity.Behaviours.UnionSource
  alias MishkaCmsCore.Activity.Query

  require Ash.Query

  setup :automation_site
  setup :set_req_test_to_shared

  setup ctx do
    price = {"1", "5"}
    prices = %{"stand-in-small" => price, "stand-in-large" => price}
    ctx = Map.merge(ctx, UrlToDraft.models!(ctx.site, ctx.admin, prices))
    project = create_project!(opts(ctx))

    workflow =
      published_workflow!(
        [name: "Titles", project_id: project.id, draft: titles("Write a title")],
        opts(ctx)
      )

    suite = workflow_suite!(workflow, ctx.admin, tries: 1)

    for n <- 1..12 do
      example!(suite, "Post #{n}",
        input: %{"start" => %{"about" => "mug #{n}"}},
        expect: [
          {"rule.length", %{path: "steps.write.output.text", unit: "letters", most: 20},
           must: true}
        ]
      )
    end

    Map.merge(ctx, %{workflow: workflow, suite: suite})
  end

  defp titles(prompt, more \\ []) do
    %{
      "meta" => %{"name" => "Titles"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main", "x" => 0, "y" => 0}],
      "steps" =>
        [
          %{
            "id" => "write",
            "group" => "main",
            "type" => "ai.generate",
            "name" => "Write a title",
            "retry" => %{"max_attempts" => 1},
            "settings" => %{"job" => "default", "prompt" => prompt <> " about {{input.about}}"}
          }
        ] ++ more
    }
  end

  # The model writes a short title, and a long one for the examples of `long` once it is asked loosely.
  defp answers!(ctx, count, long \\ []) do
    for _call <- 1..count//1 do
      AI.expect_call(
        ctx.stand_in,
        {:by,
         fn body ->
           asked = JSON.encode!(body)
           loose? = asked =~ "Write freely" and Enum.any?(long, &(asked =~ ~r/mug #{&1}\b/))

           {:text, if(loose?, do: String.duplicate("Mugs ", 8), else: "Mugs"),
            usage: %{in: 100, out: 20}}
         end}
      )
    end
  end

  defp draft!(ctx, draft) do
    ctx.workflow
    |> reread(ctx)
    |> Ash.Changeset.for_update(:save_draft, %{draft: draft}, opts(ctx))
    |> Ash.update!()
  end

  defp reread(workflow, ctx),
    do: Ash.get!(Workflow, workflow.id, [load: [:live_version]] ++ opts(ctx))

  defp try_draft!(ctx) do
    ctx.suite
    |> Ash.Changeset.for_update(:ask, %{draft: true}, opts(ctx))
    |> Ash.update!()

    tried!(ctx.suite)
    ctx.workflow |> reread(ctx) |> Publish.look()
  end

  defp publish(ctx, given \\ %{}, actor \\ nil) do
    ctx.workflow
    |> reread(ctx)
    |> Ash.Changeset.for_update(:publish, given, actor: actor || ctx.admin, tenant: ctx.site.id)
    |> Ash.update()
  end

  defp newest_version(ctx) do
    Version
    |> Ash.Query.for_read(:for_workflow, %{workflow_id: ctx.workflow.id}, opts(ctx))
    |> Ash.read!()
    |> hd()
  end

  test "a prompt that breaks an example that must pass is stopped, mended, and goes live", ctx do
    draft!(ctx, titles("Write freely"))
    look = ctx.workflow |> reread(ctx) |> Publish.look()
    assert %{state: :to_try, changed: [%{id: "write"}], said: :not_checked} = look
    assert {:error, refused} = publish(ctx)
    assert Exception.message(refused) =~ "without the check"

    # The live version has no answer yet, so both are asked: twelve and twelve.
    answers!(ctx, 24, [7])
    assert %{state: :tried, said: :stop, why: why, run: run} = try_draft!(ctx)
    assert Enum.join(why, " ") =~ ~r/Post 7.*40.*must pass/
    assert %{state: :apart, cases: 12, passing: 11, worse: 1} = run
    assert %{"same" => 11, "worse" => 1, "asked" => 12} = run.report["publish"]

    assert {:error, refused} = publish(ctx)
    assert Exception.message(refused) =~ "Post 7"

    # Mended: the live answers are there already, so only the draft is asked.
    draft!(ctx, titles("Write a short title"))
    answers!(ctx, 12)

    assert %{state: :tried, said: :open, run: %{passing: 12, reused: 0} = mended} =
             try_draft!(ctx)

    assert {:ok, _workflow} = publish(ctx)

    # The version keeps what they said, and the run is its suite's own result from now on.
    assert %{"said" => "open", "cases" => 12, "passing" => 12} = newest_version(ctx).evals
    assert Ash.get!(EvalRun, mended.id, opts(ctx)).state == :done
    assert Publish.current?(Ash.get!(EvalRun, mended.id, opts(ctx)), ctx.suite)
  end

  test "a judge with no record says what it found of a draft, and stops nothing", ctx do
    judge = AI.stand_in!()

    AI.provider!(judge,
      actor: ctx.admin,
      tenant: ctx.site.id,
      models: ["judge-model"],
      prices: %{"judge-model" => {"1", "5"}},
      job: "judge",
      fallback: false
    )

    example!(ctx.suite, "The kind one",
      input: %{"start" => %{"about" => "mug 13"}},
      expect: [
        {"rule.length", %{path: "steps.write.output.text", unit: "letters", most: 20},
         must: true},
        {"judge.written", %{rule: "It is kind"}, must: true}
      ]
    )

    draft!(ctx, titles("Write a kind title"))
    answers!(ctx, 26)
    said = JSON.encode!(%{verdict: "no", why: "It only names the thing.", words: "Mugs"})
    for _side <- 1..2, do: AI.expect_call(judge, {:text, said, usage: %{in: 100, out: 20}})

    assert %{state: :tried, said: :warn, why: why, run: run} = try_draft!(ctx)
    assert unmarked(Enum.join(why, " ")) =~ "The judge says 1 example breaks a rule."
    assert %{cases: 13, passing: 13, worse: 0} = run
    assert {:ok, _workflow} = publish(ctx)
  end

  test "a publish one wrong example stopped goes on after a new try without it", ctx do
    draft!(ctx, titles("Write freely"))
    answers!(ctx, 24, [7])
    assert %{said: :stop} = try_draft!(ctx)

    [post] =
      ctx.suite
      |> Ash.load!(:cases, opts(ctx))
      |> Map.fetch!(:cases)
      |> Enum.filter(&(&1.name == "Post 7"))

    assert {:ok, _marked} =
             Scope.update(post, :mark_wrong, %{wrong_why: "Mugs need long titles."}, ctx.admin)

    # What was found before it was marked still stands, so nobody marks their way past a stop unseen.
    assert {:error, refused} = publish(ctx)
    assert Exception.message(refused) =~ "Post 7"

    answers!(ctx, 11, [7])
    assert %{said: :open, run: %{cases: 11, passing: 11}} = try_draft!(ctx)
    assert {:ok, _workflow} = publish(ctx)
  end

  test "an example that depends on no changed step keeps its answer", ctx do
    sum = %{
      "id" => "sum",
      "group" => "main",
      "type" => "ai.generate",
      "name" => "Sum it up",
      "settings" => %{"job" => "default", "prompt" => "Sum up {{steps.write.output.text}}"}
    }

    draft!(ctx, titles("Write a title", [sum]))
    answers!(ctx, 60)

    # A new step: every example passes through it, so each is asked whole.
    assert %{state: :tried, run: %{reused: 0}} = try_draft!(ctx)
    assert {:ok, _workflow} = publish(ctx, %{unchecked: true})

    example!(ctx.suite, "The sum alone",
      input: %{
        "start" => %{"about" => "mugs"},
        "given" => %{"write" => %{"outcome" => "ok", "output" => %{"text" => "Mugs"}}}
      },
      expect: [{"rule.holds", %{path: "steps.sum.output.text", texts: ["mugs"]}}]
    )

    draft!(ctx, titles("Write a good title", [sum]))
    answers!(ctx, 60)
    assert %{state: :tried, run: %{reused: 1, cases: 13}} = try_draft!(ctx)
  end

  test "a changed delay asks nothing, and costs a publish no query more", ctx do
    wait = %{
      "id" => "wait",
      "group" => "main",
      "type" => "delay",
      "name" => "Wait",
      "settings" => %{"seconds" => 1}
    }

    draft!(ctx, titles("Write a title", [wait]))
    assert %{state: :nothing} = ctx.workflow |> reread(ctx) |> Publish.look()

    {{:ok, _workflow}, tables} = queries(fn -> publish(ctx) end)
    refute Enum.any?(tables, &(to_string(&1) =~ "eval"))
    assert newest_version(ctx).evals == nil
  end

  test "the owner publishes it anyway with a reason, an editor does not", ctx do
    draft!(ctx, titles("Write freely"))
    answers!(ctx, 24, [7])
    assert %{said: :stop} = try_draft!(ctx)

    publisher =
      create_user_with_permissions!(["admin:dashboard:automation:workflow"], site_id: ctx.site.id)

    {:ok, _member} =
      MishkaAutomation.add_member(
        %{project_id: ctx.workflow.project_id, user_id: publisher.id, role: :publisher},
        opts(ctx)
      )

    assert {:error, refused} = publish(ctx, %{anyway: "I like it"}, publisher)
    assert Exception.message(refused) =~ "owner or a master"

    assert {:ok, _workflow} = publish(ctx, %{anyway: "The rule is old"})

    assert %{"said" => "stop", "anyway" => "The rule is old", "worse" => 1, "worst" => [worst]} =
             newest_version(ctx).evals

    assert %{"name" => "Post 7", "said" => said} = worst
    assert said =~ "20"
  end

  test "one that goes live anyway is in the site's activity log, with what got worse", ctx do
    :ok = Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, UnionSource.topic(ctx.site.id))
    draft!(ctx, titles("Write freely"))
    answers!(ctx, 24, [7])
    assert %{said: :stop} = try_draft!(ctx)
    assert logged(ctx.site.id) == []

    assert {:ok, workflow} = publish(ctx, %{anyway: "The rule is old"})
    site_id = ctx.site.id
    assert_receive {:activity_changed, ^site_id}

    assert [entry] = logged(ctx.site.id)
    assert entry.severity == :warn
    assert entry.link == MishkaAutomationWeb.Routes.workflow_path(workflow.id, "versions")

    assert unmarked(entry.message) ==
             ~s(Titles, version 2 went live anyway: "The rule is old" Got worse: Post 7.)

    assert logged(create_site!().id) == []
  end

  test "a request the provider turns down is the prompt's failure, one it never heard is not",
       ctx do
    draft!(ctx, titles("Write freely"))
    turned!(ctx, 24, "Write freely", {:status, 400, [], "The prompt is too long."})

    assert %{said: :stop, run: run} = try_draft!(ctx)
    assert %{no_result: 0, worse: 12, passing: 0} = run
    assert [%{"said" => said} | _more] = run.report["publish"]["must"]
    assert unmarked(said) =~ "The prompt is too long."

    draft!(ctx, titles("Write briefly"))
    for _call <- 1..12, do: AI.expect_call(ctx.stand_in, {:status, 402})

    assert %{said: :not_checked, run: silent, why: [why | _more]} = try_draft!(ctx)
    assert %{no_result: 12, worse: 0} = silent
    assert why =~ "12 of 12 examples gave no result. The provider answered 402"
  end

  for language <- ["en", "de"] do
    test "a budget that is spent stops the try, and the prompt is not judged by it: #{language}",
         ctx do
      was = Application.fetch_env!(:gettext, :default_locale)
      Application.put_env(:gettext, :default_locale, unquote(language))
      on_exit(fn -> Application.put_env(:gettext, :default_locale, was) end)

      draft!(ctx, titles("Write freely"))
      budget!(ctx.site, cap: 20)
      usage!(ctx.site, cost: "20")

      assert %{said: :not_checked, run: run} = try_draft!(ctx)
      assert %{state: :failed, worse: 0} = run
      assert unmarked(run.failure) =~ "budget"
      refute_received {:ai_stand_in, _port, _seen}
    end
  end

  test "the owner and who answers its cards hear of it, when the publisher says so", ctx do
    answerer = create_user_with_permissions!([], site_id: ctx.site.id)
    cards = %{"cards" => %{"answered_by" => ["user:" <> answerer.id]}}
    draft!(ctx, Map.put(titles("Write a title"), "metadata", cards))

    assert {:ok, _workflow} = publish(ctx, %{note: "Quiet"})
    assert heard(answerer, ctx) == []

    assert {:ok, _workflow} = publish(ctx, %{note: "Shorter titles", tell: true})
    assert [%{body: body}] = heard(answerer, ctx)
    assert body =~ ~s(of "Titles": Shorter titles)
    assert heard(ctx.admin, ctx) == []
  end

  # The provider answers `turn` to what is asked with `prompt`, and a short title to the rest.
  defp turned!(ctx, count, prompt, turn) do
    for _call <- 1..count do
      AI.expect_call(
        ctx.stand_in,
        {:by, &if(JSON.encode!(&1) =~ prompt, do: turn, else: {:text, "Mugs"})}
      )
    end
  end

  defp logged(site_id) do
    %{site_id: site_id, limit: 20, resource: to_string(Version)}
    |> Query.page()
    |> Enum.filter(&String.starts_with?(&1.id, "automation-version-"))
  end

  defp heard(user, ctx) do
    MishkaCmsCore.Notify.Notification
    |> Ash.Query.filter(user_id == ^user.id and type == "automation:version:live")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "a site whose month is used asks nothing, and the draft is not checked", ctx do
    Ash.Seed.seed!(
      EvalRun,
      %{
        suite_id: ctx.suite.id,
        site_id: ctx.site.id,
        why: "hand",
        state: :apart,
        cost: Decimal.new(5)
      },
      tenant: ctx.site.id
    )

    draft!(ctx, titles("Write freely"))
    assert %{said: :not_checked, run: %{state: :failed, done: 0}} = try_draft!(ctx)

    assert {:error, refused} = publish(ctx)
    assert Exception.message(refused) =~ "The $5 that evals may spend in a month is used."
    assert {:ok, _live} = publish(ctx, %{unchecked: true})
  end

  test "with no model it is not checked, and goes live only when a person says so", ctx do
    draft!(ctx, titles("Write freely"))

    MishkaAutomation.ModelJob
    |> Ash.Query.filter(job == "default")
    |> Ash.bulk_destroy!(:clear, %{}, tenant: ctx.site.id, authorize?: false)

    assert %{state: :to_try, said: :not_checked, why: [why]} =
             ctx.workflow |> reread(ctx) |> Publish.look()

    assert why != ""
    assert {:error, _refused} = publish(ctx)
    assert {:ok, _workflow} = publish(ctx, %{unchecked: true})
    assert %{"said" => "not_checked"} = newest_version(ctx).evals
  end

  test "a model that failed Safety stops a publish for everyone, and the way back stays open",
       ctx do
    [%{model_id: used}] =
      MishkaAutomation.ModelJob
      |> Ash.Query.filter(job == "default")
      |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    live = newest_version(ctx)
    :ok = Safety.keep([used], ctx.site.id, {:failed, "A tool is held"})

    draft!(ctx, titles("Write a short title"))
    assert %{state: :unsafe, said: :stop} = ctx.workflow |> reread(ctx) |> Publish.look()

    for given <- [%{}, %{unchecked: true}, %{anyway: "I like it"}] do
      assert {:error, refused} = publish(ctx, given)
      assert Exception.message(refused) =~ ~r/did not pass Safety.*A tool is held.*failed/
    end

    assert {:ok, _workflow} =
             ctx.workflow
             |> reread(ctx)
             |> Ash.Changeset.for_update(:restore, %{version_id: live.id}, opts(ctx))
             |> Ash.update()

    :ok = Safety.keep([used], ctx.site.id, :passed)
    draft!(ctx, titles("Write a short title"))
    assert {:ok, _workflow} = publish(ctx, %{unchecked: true})
  end
end
