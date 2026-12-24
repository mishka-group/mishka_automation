# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.FactoryTemplatesTest do
  @moduledoc """
  The templates of the software factory (#40) as a site uses them, each made from the gallery with its
  answers, published and run by the real engine (`MishkaAutomation.Test.Ready`), GitHub and the live
  site played by the net's stub (`MishkaAutomation.Test.CodeShelf`):

    * "De-duplicate first" tells a person which open work a new issue is like, once, and nobody when
      nothing is;
    * "Post-deploy check" waits, checks the live site, and a failure starts the workflow that listens
      for its signal;
    * "CVE watch" cannot be used yet and says why; what comes before its coding step is run.
  """
  # The net's stub is the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.CodeShelf, only: [silent!: 0, stand!: 1]
  import MishkaAutomation.Test.Ready
  import Req.Test, only: [set_req_test_to_shared: 1]

  require Ash.Query

  alias MishkaAutomation.Hooks.CodingTemplates
  alias MishkaAutomation.{Run, Template, Wait}
  alias MishkaAutomation.Test.{CodeShelf, UrlToDraft}
  alias MishkaCmsCore.Notify.Notification

  @issues "GET /repos/octo-org/site/issues"
  @alerts "GET /repos/octo-org/site/dependabot/alerts"

  setup :set_req_test_to_shared

  setup do
    ctx = site!()
    CodeShelf.connection!(opts(ctx), %{name: "GitHub"})
    ctx
  end

  defp told(ctx) do
    Notification
    |> Ash.Query.filter(user_id == ^ctx.admin.id and type == "automation:step:notify")
    |> Ash.read!(authorize?: false)
  end

  defp issue(number, title),
    do: %{
      "number" => number,
      "title" => title,
      "html_url" => "https://github.com/octo-org/site/issues/#{number}"
    }

  test "each is in the gallery, and one that may be used is made with no problem", ctx do
    read = %{site_id: ctx.site.id, actor: ctx.admin}

    entries =
      for %{group: "Engineering", key: key} = entry <- Template.list(read),
          do: {key, entry.refused}

    for {key, why} <- [{"cve_watch", "coding step"}, {"post_deploy", nil}, {"dedupe", nil}] do
      assert {^key, refused} = List.keyfind(entries, key, 0)
      assert (refused || "") =~ (why || "") and is_nil(refused) == is_nil(why)
    end

    for module <- CodingTemplates.templates(), key = module.info().key, key != "cve_watch" do
      workflow = MishkaAutomation.create_from_template!(key, %{}, opts(ctx))
      assert {key, workflow.draft_problems} == {key, []}

      ids = Enum.map(workflow.draft["steps"], & &1["id"])
      refute Enum.any?(workflow.draft["groups"], &(&1["key"] in ids))
    end
  end

  describe "de-duplicate first" do
    defp opened(title, action \\ "opened"),
      do: %{"action" => action, "issue" => %{"number" => 12, "title" => title}}

    setup ctx do
      %{workflow: made!(ctx, "dedupe", %{"repo" => "octo-org/site"}, 4)}
    end

    test "tells the person which open work the new issue is like", ctx do
      stand!(%{@issues => [issue(3, "Cart loses lines on reload"), issue(12, "The cart")]})
      run = run!(ctx, ctx.workflow, opened("The cart loses its lines on a reload"))
      assert run.state == :succeeded

      assert [%{title: title, body: body}] = told(ctx)
      assert title =~ "octo-org/site"
      assert body =~ "#12: The cart loses its lines on a reload"

      assert body =~
               "Issue #3: Cart loses lines on reload https://github.com/octo-org/site/issues/3"
    end

    test "tells nobody of an issue nothing is like, nor of another event", ctx do
      stand!(%{@issues => [issue(3, "The menu is too wide")]})
      run = run!(ctx, ctx.workflow, opened("The cart loses its lines on a reload"))
      assert line(run, "say_new") =~ "#12"

      silent!()
      run = run!(ctx, ctx.workflow, opened("The cart", "closed"))
      assert line(run, "not_new") =~ "opens no issue"
      assert told(ctx) == []
    end

    test "a try before GitHub is connected ends well with a sample", ctx do
      MishkaAutomation.Connection
      |> Ash.read!(opts(ctx))
      |> Enum.each(&Ash.destroy!(&1, opts(ctx)))

      silent!()

      run =
        start_run!(
          %{workflow_id: ctx.workflow.id, sandbox: true, input: opened("The cart")},
          opts(ctx)
        )

      drain()
      assert UrlToDraft.reload(ctx, run).state == :succeeded
      assert told(ctx) == []
    end
  end

  describe "the post-deploy check" do
    @answers %{"address" => "http://93.184.215.14/", "wait_seconds" => 5}

    setup ctx do
      listens = %{
        "meta" => %{"name" => "A deploy failed"},
        "triggers" => [%{"type" => "signal", "settings" => %{"name" => "deploy.failed"}}],
        "groups" => [%{"key" => "main", "name" => "Main"}],
        "steps" => [
          %{
            "id" => "say",
            "group" => "main",
            "type" => "flow.log",
            "name" => "Say it",
            "settings" => %{"message" => "{{input.address}} {{input.status}} {{input.reason}}"}
          }
        ]
      }

      heard = published_workflow!(%{project_id: ctx.project.id, draft: listens}, opts(ctx))
      %{workflow: made!(ctx, "post_deploy", @answers, 4), heard: heard}
    end

    defp deployed!(ctx) do
      waiting = run!(ctx, ctx.workflow)
      assert waiting.state == :waiting, "it waits until the new version is up"

      # Its time is over now: no test waits on the clock.
      Wait
      |> Ash.Query.filter(run_id == ^waiting.id)
      |> Ash.read_one!(tenant: ctx.site.id, authorize?: false)
      |> Ash.Seed.update!(%{until: DateTime.add(DateTime.utc_now(), -1, :second)})

      drain(scheduled: true)
      UrlToDraft.reload(ctx, waiting)
    end

    defp heard(ctx),
      do:
        Run
        |> Ash.Query.filter(workflow_id == ^ctx.heard.id)
        |> Ash.read!(tenant: ctx.site.id, authorize?: false)

    test "ends on a line when the live site is well", ctx do
      stand!(%{"GET /" => %{"ok" => true}})
      run = deployed!(ctx)
      assert run.state == :succeeded
      assert line(run, "all_well") =~ "is well"
      assert {heard(ctx), told(ctx)} == {[], []}
    end

    test "a failure comes back as a signal another workflow starts on, and a person is told",
         ctx do
      stand!(%{"GET /" => {503, %{"message" => "Down"}}})
      run = deployed!(ctx)
      assert run.state == :succeeded

      assert [%{state: :succeeded} = started] = heard(ctx)
      assert line(started, "say") =~ ~r"http://93.184.215.14/ 503 .*503"
      assert [%{title: title, body: body}] = told(ctx)
      assert title =~ "not well after a deploy"
      assert body =~ "503"
    end
  end

  describe "the CVE watch" do
    defp alert(package, severity),
      do: %{
        "number" => 1,
        "state" => "open",
        "dependency" => %{
          "package" => %{"ecosystem" => "npm", "name" => package},
          "manifest_path" => "assets/package-lock.json"
        },
        "security_advisory" => %{
          "ghsa_id" => "GHSA-0000-0000-0000",
          "summary" => "A made-up fault",
          "severity" => severity
        },
        "security_vulnerability" => %{"first_patched_version" => %{"identifier" => "1.2.3"}}
      }

    # Its coding step is not there yet, so the draft is run with a line in its place.
    setup ctx do
      {:ok, entry} = Template.fetch("cve_watch", %{site_id: ctx.site.id, actor: ctx.admin})
      {:ok, answers} = Template.answers(entry, %{"repo" => "octo-org/site"})

      steps =
        for step <- Template.draft(entry, answers)["steps"] do
          case step do
            %{"type" => "agent.session", "settings" => %{"input" => [%{"value" => value}]}} ->
              %{step | "type" => "flow.log", "settings" => %{"message" => value}}

            _built ->
              step
          end
        end

      draft = entry |> Template.draft(answers) |> Map.put("steps", steps)
      workflow = published_workflow!(%{project_id: ctx.project.id, draft: draft}, opts(ctx))
      %{workflow: at_level!(workflow, 4)}
    end

    test "is not made while its coding step is not there", ctx do
      assert {:error, refused} =
               MishkaAutomation.create_from_template("cve_watch", %{}, opts(ctx))

      assert Exception.message(refused) =~ "coding step"
    end

    test "hands the open advisories of the severity asked for on, one a line", ctx do
      stand!(%{@alerts => [alert("left", "high"), alert("right", "critical")], @issues => []})
      run = run!(ctx, ctx.workflow)

      assert line(run, "task") ==
               "left in assets/package-lock.json: A made-up fault (GHSA-0000-0000-0000), fixed in 1.2.3\n" <>
                 "right in assets/package-lock.json: A made-up fault (GHSA-0000-0000-0000), fixed in 1.2.3"

      assert_received {:asked, @alerts,
                       %{query: %{"severity" => "high,critical", "state" => "open"}}}
    end

    test "gives no second task while one is open, and none on a night with nothing listed", ctx do
      stand!(%{
        @alerts => [alert("left", "high")],
        @issues => [issue(3, "Update the packages with a known advisory")]
      })

      run = run!(ctx, ctx.workflow)
      assert {output(run, "task"), line(run, "say_open") =~ "Issue #3"} == {nil, true}

      stand!(%{@alerts => []})
      run = run!(ctx, ctx.workflow)
      assert {output(run, "task"), line(run, "say_well") =~ "No advisory"} == {nil, true}
    end
  end
end
