# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Hosts.GitHub.FlakyTestsTest do
  @moduledoc """
  The step `github.flaky_tests` in the real engine. The build that failed and then passed is a real
  one of the public repository mishka-group/mishka_gervaz, read on 2026-12-27 and cut to the fields
  Automation reads (`test/fixtures/coding/flaky_build.json`); the other answers are written from
  GitHub's docs in the same shape.
  """
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  use MishkaAutomation.Test.StepTypeCase,
    module: MishkaAutomation.Coding.Hosts.GitHub.FlakyTests,
    output: %{
      "count" => 1,
      "found" => [
        %{
          "test" => "adds two (ShopTest)",
          "job" => "test",
          "step" => "",
          "workflow" => "CI",
          "failed" => 1,
          "tries" => 2,
          "commits" => ["aaaa"],
          "url" => "https://x"
        }
      ],
      "lines" =>
        "- adds two (ShopTest) (CI, test): failed 1 of 2 builds of the same code, https://x",
      "builds" => 2,
      "all" => true
    }

  import MishkaAutomation.Test.CodeShelf
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Coding
  alias MishkaAutomation.Settings.Installed
  alias MishkaAutomation.StepRun

  @moduletag :capture_log

  @runs "GET /repos/octo-org/site/actions/runs"
  @flaky "a URL the reader goes to is followed while a pick loads (MishkaGervaz.Table.Web.UrlSyncLiveTest)"

  setup :set_req_test_to_shared
  setup :automation_site

  defp jobs_of(id), do: "GET /repos/octo-org/site/actions/runs/#{id}/jobs"
  defp log_of(id), do: "GET /repos/octo-org/site/actions/jobs/#{id}/logs"

  defp build(id, conclusion, more \\ %{}) do
    Map.merge(
      %{
        "id" => id,
        "workflow_id" => 1,
        "name" => "CI",
        "head_sha" => String.duplicate("c", 40),
        "conclusion" => conclusion,
        "run_attempt" => 1,
        "head_repository" => %{"full_name" => "octo-org/site"}
      },
      more
    )
  end

  defp job(id, conclusion, minute, more \\ %{}) do
    Map.merge(
      %{
        "id" => id,
        "name" => "test",
        "conclusion" => conclusion,
        "completed_at" => "2026-12-26T10:#{minute}:00Z",
        "html_url" => "https://github.com/octo-org/site/actions/runs/1/job/#{id}",
        "steps" => [%{"name" => "Run the tests", "conclusion" => conclusion}]
      },
      more
    )
  end

  defp builds(all), do: %{"total_count" => length(all), "workflow_runs" => all}
  defp jobs(all), do: %{"total_count" => length(all), "jobs" => all}

  defp looked!(ctx, opts \\ []) do
    draft = %{
      "meta" => %{"name" => "Look for flaky ones"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [
        %{
          "id" => "look",
          "group" => "main",
          "type" => "github.flaky_tests",
          "name" => "Look",
          "settings" => %{"connection" => "Code", "repository" => key()}
        }
      ]
    }

    by = [actor: ctx.admin, tenant: ctx.site.id]
    sandbox? = Keyword.get(opts, :sandbox, false)

    workflow =
      case sandbox? do
        true -> create_workflow!(%{project_id: ctx.project.id, draft: draft}, by)
        false -> published_workflow!(%{project_id: ctx.project.id, draft: draft}, by)
      end

    run = start_run!(%{workflow_id: workflow.id, sandbox: sandbox?}, by)
    drain()

    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
  end

  describe "with GitHub connected" do
    setup ctx, do: %{connection: connection!(actor: ctx.admin, tenant: ctx.site.id)}

    test "names the test of a real build that failed, and passed when it was run again", ctx do
      %{"runs" => %{"workflow_runs" => runs} = answer, "jobs" => jobs, "log" => log} =
        "test/fixtures/coding/flaky_build.json" |> File.read!() |> JSON.decode!()

      own = for run <- runs, do: put_in(run, ["head_repository", "full_name"], key())
      [%{"id" => again}] = Enum.filter(runs, &(&1["run_attempt"] > 1))
      [%{"id" => failed}] = Enum.filter(jobs["jobs"], &(&1["conclusion"] == "failure"))

      stand!(%{
        @runs => %{answer | "workflow_runs" => own},
        jobs_of(again) => jobs,
        log_of(failed) => {302, %{}, %{"location" => "https://93.184.215.35/a-log"}},
        "GET /a-log" => {:text, log}
      })

      step = looked!(ctx)
      assert {step.state, step.outcome} == {:succeeded, "found"}

      assert %{"count" => 1, "builds" => 8, "all" => true, "found" => [found]} = step.output

      assert %{
               "test" => @flaky,
               "job" => "ci / test (1)",
               "workflow" => "CI",
               "failed" => 1,
               "tries" => 2,
               "commits" => ["40af388b" <> _rest]
             } = found

      assert step.output["lines"] =~ "- a URL the reader goes to is followed while a pick loads"
      assert step.output["lines"] =~ "failed 1 of 2 builds of the same code, https://github.com/"

      assert_received {:asked, @runs,
                       %{query: %{"status" => "completed", "created" => ">=" <> _}}}

      assert_received {:asked, "GET /a-log", %{headers: headers}}
      refute Map.has_key?(headers, "authorization"), "the store of the logs gets no token"
      refute inspect(step) =~ token()
    end

    test "puts the failures of one test on several commits together, the most first", ctx do
      other = String.duplicate("d", 40)
      log = fn names -> {:text, Enum.map_join(names, "\n", &"  1) test #{&1} (ShopTest)")} end

      stand!(%{
        @runs =>
          builds([
            build(1, "failure"),
            build(2, "success"),
            build(3, "success", %{"head_sha" => other, "run_attempt" => 2})
          ]),
        jobs_of(1) => jobs([job(11, "failure", 10)]),
        jobs_of(2) => jobs([job(12, "success", 20)]),
        jobs_of(3) => jobs([job(13, "failure", 30), job(14, "success", 40)]),
        log_of(11) => log.(["adds two", "@octocat fixes #12"]),
        log_of(13) => log.(["adds two"])
      })

      step = looked!(ctx)
      assert [first, second] = step.output["found"]
      assert {first["test"], first["failed"], first["tries"]} == {"adds two (ShopTest)", 2, 4}
      assert length(first["commits"]) == 2
      assert second["test"] == "@octocat fixes #12 (ShopTest)"

      # On GitHub the list tells nobody and closes nothing.
      refute step.output["lines"] =~ "@octocat"
      refute step.output["lines"] =~ "#12"
      refute step.output["lines"] =~ "fixes"
    end

    test "a job with no test in its log counts when it passed later, not when the world changed",
         ctx do
      audit = %{"name" => "audit"}

      stand!(%{
        @runs => builds([build(1, "success", %{"run_attempt" => 2})]),
        jobs_of(1) =>
          jobs([
            job(11, "failure", 10, %{
              "steps" => [%{"name" => "Start the database", "conclusion" => "failure"}]
            }),
            job(12, "success", 20),
            job(13, "success", 10, audit),
            job(14, "failure", 20, audit)
          ]),
        log_of(11) => {:text, "The network is gone"},
        log_of(14) => {:text, "A package was retired"}
      })

      assert %{output: %{"found" => [found]} = output} = looked!(ctx)
      assert {found["test"], found["job"], found["step"]} == {"", "test", "Start the database"}
      assert output["lines"] =~ "- CI, test, Start the database: failed 1 of 2"
    end

    test "a log GitHub keeps no more names no test, and stops nothing", ctx do
      stand!(%{
        @runs => builds([build(1, "success", %{"run_attempt" => 2})]),
        jobs_of(1) => jobs([job(11, "failure", 10), job(12, "success", 20)]),
        log_of(11) => {410, %{"message" => "Gone"}}
      })

      assert %{outcome: "found", output: %{"found" => [%{"test" => ""}]}} = looked!(ctx)
    end

    test "leaves out what only failed, what only passed, and the builds of a copy", ctx do
      copy = %{"run_attempt" => 3, "head_repository" => %{"full_name" => "stranger/site"}}

      stand!(%{
        @runs =>
          builds([
            build(1, "failure"),
            build(2, "success", %{"head_sha" => String.duplicate("d", 40)}),
            build(3, "success", copy),
            build(4, "success", %{"head_repository" => nil, "run_attempt" => 2})
          ])
      })

      step = looked!(ctx)
      assert {step.outcome, step.output["count"], step.output["builds"]} == {"none", 0, 2}
      assert_received {:asked, @runs, _request}
      refute_received {:asked, _jobs, _request}
    end

    test "reads three hundred builds, and says when there were more", ctx do
      stand!(%{
        @runs => fn %{query: %{"page" => page, "per_page" => "100"}} ->
          first = String.to_integer(page) * 1000
          builds(for n <- 1..100, do: build(first + n, "failure"))
        end
      })

      step = looked!(ctx)
      assert {step.output["builds"], step.output["all"]} == {300, false}
      refute_received {:asked, @runs, %{query: %{"page" => "4"}}}
    end

    test "says what is wrong: a token that may not read them, agents switched off", ctx do
      needs = %{"x-accepted-github-permissions" => "actions=read"}
      stand!(%{@runs => {403, %{"message" => "Not accessible"}, needs}})
      assert looked!(ctx).error =~ "It needs: actions=read"

      {:ok, _off} = Installed.set(ctx.admin, ctx.site.id, Coding.plugin(), false, "Not now")
      silent!()
      assert looked!(ctx).error =~ "switched off"
    end
  end

  test "a try takes a sample while GitHub is not connected", ctx do
    silent!()
    step = looked!(ctx, sandbox: true)
    assert {step.outcome, step.output["sample"]} == {"found", true}
  end
end
