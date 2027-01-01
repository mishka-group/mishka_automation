# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.CoreTemplatesTest do
  # Req.Test's stub is shared with the engine's job process.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Req.Test, only: [set_req_test_to_shared: 1]

  alias MishkaAutomation.Dev.Generator
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.{Run, StepRun}
  alias MishkaAutomation.Template.{CallAfterApproval, NightlyCveCheck, ShareMastodon}
  alias MishkaAutomation.Template.Page.AnswersForm
  alias MishkaAutomation.Template.Questions
  alias MishkaAutomation.TriggerType.Schedule

  require Ash.Query

  # Public addresses written as IPs, so the check needs no DNS; Req.Test answers for them.
  @public "https://93.184.215.14"
  @other "https://93.184.215.15"

  setup :set_req_test_to_shared

  setup do
    site = create_site!()
    # A template that translates has nothing to offer on a site of one language.
    {:ok, _} = MishkaCmsCore.Settings.put("site.languages", ["en", "de"], site_id: site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)

    _project =
      create_project!(%{name: "Monitoring"}, actor: admin, tenant: site.id)

    %{site: site, admin: admin, opts: [actor: admin, tenant: site.id]}
  end

  defp make(ctx, key, answers \\ %{}) do
    MishkaAutomation.create_from_template!(key, %{answers: answers, try: true}, ctx.opts)
  end

  defp try!(ctx, workflow, input) do
    run =
      start_run!(
        %{workflow_id: workflow.id, sandbox: true, input: input},
        ctx.opts
      )

    drain()
    {Ash.get!(Run, run.id, ctx.opts), steps(ctx, run)}
  end

  # A try published, so it runs for real; a step that reaches outside runs alone at level 4.
  defp ran!(ctx, workflow, input) do
    {:ok, published} = MishkaAutomation.publish_workflow(workflow, %{}, ctx.opts)
    published = at_level!(published, 4)
    run = start_run!(%{workflow_id: published.id, input: input}, ctx.opts)
    drain()
    {Ash.get!(Run, run.id, ctx.opts), steps(ctx, run)}
  end

  # A step that waited for an answer has a second record from its wake: the newest one is kept.
  defp steps(ctx, run) do
    StepRun
    |> Ash.Query.filter(run_id == ^run.id)
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read!(ctx.opts)
    |> Map.new(&{&1.step_id, &1})
  end

  # The connections the templates offer by default, and the answers no default can give: a channel
  # of the site.
  defp needed(ctx) do
    MishkaAutomation.Test.BlogDesk.install!()

    # A publish refuses a connection the site does not have.
    for name <- [
          CallAfterApproval.connection(),
          NightlyCveCheck.connection(),
          ShareMastodon.connection()
        ] do
      MishkaAutomation.create_connection!(
        %{
          name: name,
          kind: "api_key",
          base_url: "https://service.example.com",
          secret: "the-service-secret-value"
        },
        ctx.opts
      )
    end

    channel =
      [name: "News", connection: CallAfterApproval.connection()]
      |> Keyword.merge(ctx.opts)
      |> Generator.channel()
      |> Generator.generate()

    %{"share_post" => %{"channel" => MishkaAutomation.Channel.key(channel)}}
  end

  test "every core template builds, publishes and lists its steps", ctx do
    needed = needed(ctx)

    for module <- MishkaAutomation.Template.Core.templates() do
      key = Plugins.key(module)
      workflow = make(ctx, key, needed[key] || %{})
      assert workflow.draft_problems == [], "#{key}: #{inspect(workflow.draft_problems)}"

      assert {:ok, %{state: :active}} =
               MishkaAutomation.publish_workflow(workflow, %{}, ctx.opts)
    end
  end

  test "a card says when its template starts in the words its sentence and its trigger have" do
    for module <- Plugins.all(:templates),
        info = module.info(),
        info.settings && is_map_key(struct(info.settings), :how_often) do
      {:ok, answers} = info.settings.builder(%{})
      starts = answers |> Questions.schedule_words() |> unmarked()
      trigger = Schedule.title(Questions.schedule(answers))

      assert unmarked(trigger) == starts
      assert answers |> module.describe() |> unmarked() |> String.starts_with?(starts), info.key

      with [_all, said] <- Regex.run(~r/^(Every \S+)/, info.summary),
           do: assert(String.starts_with?(starts <> " ", said <> " "), "#{info.key}: #{said}")
    end
  end

  test "a needed question left empty is refused, in the form and from code, for every template",
       ctx do
    for module <- Plugins.all(:templates), key = Plugins.key(module) do
      asked = %{template: key, actor: ctx.opts[:actor], site_id: ctx.opts[:tenant]}

      {:ok, entry} = MishkaAutomation.Template.fetch(key, asked)
      answers = MishkaAutomation.Template.default_answers(entry, asked)

      # What no default can answer opens empty and is refused so: an address, a repository or a
      # channel only an example stands for, and the digest's tool on a site with no Blog.
      examples =
        for question <- AnswersForm.keys(asked),
            question[:required] &&
              (to_string(question[:placeholder]) =~ "example.com" or
                 question[:name] in [:repo, :channel, :tool]),
            do: question[:name]

      unpicked = for %{field: field} <- AnswersForm.unanswered(asked, answers), do: field
      assert {key, Enum.sort(unpicked)} == {key, Enum.sort(examples)}

      assert {key, []} ==
               {key, for(name <- examples, answers[to_string(name)] not in [nil, ""], do: name)}

      for question <- AnswersForm.keys(asked), question[:required], name = question[:name] do
        open = AnswersForm.unanswered(asked, Map.delete(answers, to_string(name)))

        assert {key, name, true} ==
                 {key, name, %{field: name, message: "This is needed."} in open}
      end
    end

    assert {:error, error} =
             MishkaAutomation.create_from_template(
               "watch_site",
               %{answers: %{"address" => ""}},
               ctx.opts
             )

    assert Exception.message(error) =~ "address: This is needed."
  end

  test "no core template gives a group the id of a step or a start, so opening it renames nothing",
       ctx do
    needed = needed(ctx)

    for module <- MishkaAutomation.Template.Core.templates() do
      key = Plugins.key(module)
      draft = make(ctx, key, needed[key] || %{}).draft

      starts =
        for start <- MishkaAutomation.Workflow.Draft.starts(draft), start.key, do: start.key

      ids = MapSet.new(starts ++ Enum.map(draft["steps"], & &1["id"]))
      clashes = for %{"key" => group} <- draft["groups"], group in ids, do: group

      assert clashes == [], "#{key}: group keys #{inspect(clashes)} are also step or start ids"
    end
  end

  test "watching a site checks it in the sandbox and asks nobody while it is well", ctx do
    stub_net(&Plug.Conn.send_resp(&1, 200, "ok"))
    workflow = make(ctx, "watch_site", %{"address" => @public, "approver" => "role:publisher"})

    assert [%{"type" => "schedule"}] = workflow.draft["triggers"]

    assert [_check, %{"settings" => %{"answered_by" => ["role:publisher"]}}] =
             workflow.draft["steps"]

    {run, steps} = try!(ctx, workflow, %{})
    assert run.state == :succeeded
    assert steps["check"].outcome == "healthy"
    refute Map.has_key?(steps, "tell")
  end

  test "a site address that is not a web address is refused with its sentence", ctx do
    assert {:error, error} =
             MishkaAutomation.create_from_template(
               "watch_site",
               %{answers: %{"address" => "ftp://x"}},
               ctx.opts
             )

    assert Exception.message(error) =~ "http"
  end

  test "calling a service after one approval only writes the call down in the sandbox", ctx do
    stub_net(fn _conn -> flunk("a sandbox run sent a request") end)
    workflow = make(ctx, "call_after_approval", %{"path" => "/hooks/in"})

    assert [%{kind: :connection, name: "The service"}] =
             CallAfterApproval.info().needs

    call = Enum.find(workflow.draft["steps"], &(&1["id"] == "call"))
    assert call["settings"]["connection"] == "The service"
    assert call["settings"]["url"] == "/hooks/in"

    {run, steps} = try!(ctx, workflow, %{"message" => "Hello"})
    assert run.state == :succeeded
    assert steps["approve"].output["answered_by"] == "sandbox"
    assert steps["call"].recorded
  end

  test "checking a list of addresses checks each item and gathers the answers", ctx do
    stub_net(fn conn ->
      case conn.host do
        "93.184.215.14" -> Plug.Conn.send_resp(conn, 200, "ok")
        _other -> Plug.Conn.send_resp(conn, 503, "down")
      end
    end)

    workflow = make(ctx, "check_addresses")

    assert MishkaAutomation.Template.CheckAddresses.info().settings ==
             MishkaAutomation.Template.CheckAddresses.Asks

    {run, _steps} =
      try!(ctx, workflow, %{"addresses" => [%{"address" => @public}, %{"address" => @other}]})

    assert run.state == :succeeded

    outcomes =
      StepRun
      |> Ash.Query.filter(run_id == ^run.id and step_id == "check")
      |> Ash.read!(ctx.opts)
      |> Enum.map(& &1.outcome)
      |> Enum.sort()

    assert outcomes == ["healthy", "unhealthy"]
  end

  describe "the templates with no AI of #156" do
    test "a welcome email starts on a sign-up and writes the email down in the sandbox", ctx do
      workflow =
        make(ctx, "welcome_email", %{"subject" => "Hello", "body" => "Hi {{input.email}}"})

      assert [%{"type" => "event", "settings" => %{"event" => event}}] =
               workflow.draft["triggers"]

      assert event == MishkaAutomation.Template.WelcomeEmail.event()

      {run, steps} = try!(ctx, workflow, %{"email" => "ana@example.org"})
      assert run.state == :succeeded
      assert steps["welcome"].recorded

      assert steps["welcome"].output["would"] == %{
               "to" => "ana@example.org",
               "subject" => "Hello",
               "body" => "Hi ana@example.org"
             }
    end

    test "a welcome email, run for real, sends it and says so", ctx do
      {run, steps} = ran!(ctx, make(ctx, "welcome_email"), %{"email" => "ana@example.org"})
      assert run.state == :succeeded
      assert steps["welcome"].outcome == "sent"

      assert [%{"text" => "An email was sent to ana@example.org"}] =
               steps["welcome"].output["made"]
    end

    test "a daily digest reads through a tool, counts and lists, then sends one email", ctx do
      MishkaCmsCore.Test.Installer.register!(
        MishkaAutomation.Test.Hooks.Tools,
        MishkaCmsCore.Agent.Operation.event()
      )

      answers = %{
        "to" => "team@example.org",
        "tool" => "automation_test:project:read",
        "field" => "name"
      }

      workflow = make(ctx, "daily_digest", answers)

      assert [%{"type" => "schedule", "settings" => %{"cron" => "0 2 * * *"}}] =
               workflow.draft["triggers"]

      assert Enum.map(workflow.draft["steps"], & &1["type"]) ==
               ["cms.tool_call", "data.transform", "cms.send_email", "flow.log"]

      {tried, steps} = try!(ctx, workflow, %{})
      assert tried.state == :succeeded
      assert steps["read"].recorded
      assert steps["sum"].output["count"] == 0
      assert steps["send"].output["would"]["to"] == "team@example.org"

      {run, steps} = ran!(ctx, workflow, %{})
      assert run.state == :succeeded
      assert steps["sum"].output == %{"count" => 1, "titles" => "Monitoring"}
      assert steps["send"].outcome == "sent"

      later = DateTime.utc_now() |> DateTime.add(1, :hour) |> DateTime.to_iso8601()
      {_run, steps} = ran!(ctx, workflow, %{"since" => later})
      assert steps["sum"].output == %{"count" => 0, "titles" => ""}

      for n <- 1..21, do: MishkaAutomation.create_project!(%{name: "P#{n}"}, ctx.opts)
      {_run, steps} = ran!(ctx, workflow, %{})

      # The project the first digest told of is not told again.
      assert steps["sum"].output["count"] == 21
      refute steps["sum"].output["titles"] =~ "Monitoring"
      assert steps["sum"].output["titles"] =~ ~r/\nand 1 more$/
    end

    test "a daily digest to a text that is no address is refused under its question", ctx do
      answers = %{"to" => "not an address"}

      assert {:error, error} =
               MishkaAutomation.create_from_template(
                 "daily_digest",
                 %{answers: answers},
                 ctx.opts
               )

      assert error |> Exception.message() |> unmarked() =~ "This is no email address"
    end

    test "a daily digest whose tool the site has ask first says why no digest was sent", ctx do
      MishkaCmsCore.Test.Installer.register!(
        MishkaAutomation.Test.Hooks.Tools,
        MishkaCmsCore.Agent.Operation.event()
      )

      tool = "automation_test:project:read"

      {:ok, _asks} =
        MishkaAutomation.Settings.StandIns.set_tool_policy(
          ctx.admin,
          ctx.site.id,
          MishkaAutomation.Tools.of(tool),
          :ask
        )

      workflow = make(ctx, "daily_digest", %{"to" => "team@example.org", "tool" => tool})
      {run, _steps} = ran!(ctx, workflow, %{})
      assert run.state == :waiting

      [card] = Enum.filter(MishkaAutomation.list_waits!(ctx.opts), &(&1.run_id == run.id))
      next = Enum.map(card.decision["next"], & &1["text"])
      assert "Send the digest" in next
      refute "Say why there is no digest" in next
      refusal = %{"answer" => "rejected", "note" => "Not on a holiday."}
      MishkaAutomation.answer_wait!(card, refusal, ctx.opts)
      drain()

      assert %{state: :succeeded, warned: true} = Ash.get!(Run, run.id, ctx.opts)
      steps = steps(ctx, run)
      assert steps["read"].outcome == "rejected"
      assert steps["refused"].output["message"] =~ "Not on a holiday."
      refute is_map_key(steps, "send")
    end

    test "a nightly CVE check asks the feed and tells a person when a package is listed", ctx do
      stub_net(fn conn ->
        Req.Test.json(conn, %{"vulns" => [%{"id" => "GHSA-1"}, %{"id" => "GHSA-2"}]})
      end)

      {:ok, _feed} =
        MishkaAutomation.create_connection(
          %{
            name: NightlyCveCheck.connection(),
            kind: "api_key",
            base_url: @public,
            secret: "a-long-secret-1"
          },
          ctx.opts
        )

      workflow = make(ctx, "nightly_cve_check", %{"approver" => "role:publisher"})

      assert [%{kind: :connection, name: "The advisory feed"}] =
               NightlyCveCheck.info().needs

      {tried, steps} = try!(ctx, workflow, %{})
      assert tried.state == :succeeded
      assert steps["feed"].recorded

      {run, steps} = ran!(ctx, workflow, %{})
      assert run.state == :succeeded
      assert steps["count"].output["count"] == 2
      assert steps["listed"].outcome == "true"
      assert steps["tell"].outcome == "sent"
      assert steps["tell"].output["to"] == ["role:publisher"]
    end
  end

  describe "every option of a template reaches its draft" do
    test "watching a site: its schedule, its check and its card", ctx do
      workflow =
        make(ctx, "watch_site", %{
          "address" => @public,
          "approver" => "role:publisher",
          "how_often" => "cron",
          "cron" => "0 9 * * 1",
          "timezone" => "Europe/Berlin",
          "missed" => "skip",
          "expect_status" => "200, 204",
          "max_latency_ms" => "500",
          "contains" => "ok",
          "prompt" => "Look at the shop",
          "timeout_hours" => "4",
          "on_timeout" => "fail"
        })

      assert [
               %{
                 "settings" => %{
                   "cron" => "0 9 * * 1",
                   "timezone" => "Europe/Berlin",
                   "missed" => "skip"
                 }
               }
             ] =
               workflow.draft["triggers"]

      [check, tell] = workflow.draft["steps"]

      assert check["settings"] == %{
               "url" => @public,
               "expect_status" => [200, 204],
               "max_latency_ms" => 500,
               "contains" => "ok"
             }

      assert tell["settings"] == %{
               "prompt" => "Look at the shop",
               "answered_by" => ["role:publisher"],
               "timeout_hours" => 4,
               "on_timeout" => "fail"
             }

      assert unmarked(workflow.draft["meta"]["description"]) =~ "Every Monday at 09:00 it"
      assert workflow.draft_problems == []
    end

    test "watching a site: a picked choice makes its cron line, the card keeps its own text",
         ctx do
      workflow = make(ctx, "watch_site", %{"address" => @public, "how_often" => "hour"})

      assert [%{"settings" => %{"cron" => "0 * * * *", "timezone" => "site"}}] =
               workflow.draft["triggers"]

      assert [_check, %{"settings" => %{"prompt" => prompt} = card}] = workflow.draft["steps"]
      assert prompt =~ @public
      refute Map.has_key?(card, "timeout_hours")
    end

    test "watching a site refuses a cron line, a time zone or status codes it cannot use" do
      for {answers, field} <- [
            {%{"how_often" => "cron"}, "cron"},
            {%{"how_often" => "cron", "cron" => "every day"}, "cron"},
            {%{"timezone" => "Mars/Base"}, "timezone"},
            {%{"expect_status" => "two hundred"}, "expect_status"}
          ] do
        entry =
          MishkaAutomation.Template.Page.Entry.of_module(MishkaAutomation.Template.WatchSite)

        assert {:error, [%{field: ^field} | _rest]} =
                 MishkaAutomation.Template.answers(entry, Map.put(answers, "address", @public))
                 |> then(fn
                   {:error, refused} ->
                     {:error, Enum.map(refused, &%{&1 | field: to_string(&1.field)})}

                   other ->
                     other
                 end)
      end
    end

    test "calling a service: the connection picked is the one it calls with and needs", ctx do
      workflow =
        make(ctx, "call_after_approval", %{
          "path" => "/hooks/in",
          "connection" => "Billing",
          "method" => "PUT",
          "body" => ~s({"a": 1}),
          "on_timeout" => "approve"
        })

      call = Enum.find(workflow.draft["steps"], &(&1["id"] == "call"))

      assert call["settings"] == %{
               "method" => "PUT",
               "connection" => "Billing",
               "url" => "/hooks/in",
               "body" => ~s({"a": 1})
             }

      approve = Enum.find(workflow.draft["steps"], &(&1["id"] == "approve"))
      assert approve["settings"]["on_timeout"] == "approve"

      entry =
        MishkaAutomation.Template.Page.Entry.of_module(CallAfterApproval)

      assert [%{name: "Billing"}] =
               MishkaAutomation.Template.wanted(entry, %{"connection" => "Billing"})

      assert [%{name: "The service"}] = MishkaAutomation.Template.wanted(entry, %{})
    end

    test "checking a list: what counts as well and whether one failure stops the rest", ctx do
      workflow =
        make(ctx, "check_addresses", %{
          "expect_status" => "200",
          "max_latency_ms" => "800",
          "on_failure" => "stop"
        })

      assert [%{"rules" => %{"on_failure" => "stop"}}] = workflow.draft["groups"]

      assert [
               %{
                 "settings" => %{
                   "url_from" => "item.address",
                   "expect_status" => [200],
                   "max_latency_ms" => 800
                 }
               }
             ] =
               workflow.draft["steps"]
    end

    test "a name and a project given win over the template's", ctx do
      other = create_project!(%{name: "Other"}, actor: ctx.admin, tenant: ctx.site.id)

      workflow =
        MishkaAutomation.create_from_template!(
          "watch_site",
          %{answers: %{}, try: true, name: "Shop watch", project_id: other.id},
          ctx.opts
        )

      assert workflow.name == "Shop watch"
      assert workflow.project_id == other.id

      assert {[{"Monitoring", _first}, {"Other", _other}], first} =
               MishkaAutomation.Resources.Changes.FromTemplate.projects(
                 ctx.site.id,
                 %{group: "Monitoring"},
                 ctx.admin
               )

      assert first != other.id
    end
  end

  describe "tries nobody kept" do
    test "a try older than a day is removed with its runs; a newer try and a kept one stay",
         ctx do
      old = make(ctx, "check_addresses")
      newer = make(ctx, "check_addresses")
      kept = make(ctx, "check_addresses") |> MishkaAutomation.keep_template!(ctx.opts)
      Ash.Seed.update!(old, %{inserted_at: DateTime.add(DateTime.utc_now(), -2, :day)})
      Ash.Seed.update!(kept, %{inserted_at: DateTime.add(DateTime.utc_now(), -2, :day)})

      run =
        start_run!(%{workflow_id: old.id, sandbox: true, input: %{"addresses" => []}}, ctx.opts)

      AshOban.Test.schedule_and_run_triggers(
        {MishkaAutomation.Workflow, :sweep_template_tries},
        with_recursion: true
      )

      left =
        MishkaAutomation.Workflow
        |> Ash.read!(Keyword.put(ctx.opts, :action, :read_any))
        |> Enum.map(& &1.id)

      assert Enum.sort(left) == Enum.sort([newer.id, kept.id])
      assert {:error, _gone} = Ash.get(Run, run.id, ctx.opts)
    end

    test "the Workflows list never shows a try", ctx do
      _try = make(ctx, "check_addresses")
      kept = make(ctx, "check_addresses") |> MishkaAutomation.keep_template!(ctx.opts)

      listed = MishkaAutomation.Workflow |> Ash.Query.for_read(:lanes) |> Ash.read!(ctx.opts)
      assert Enum.map(listed, & &1.id) == [kept.id]
    end
  end

  test "a try's next start follows its schedule in its time zone", ctx do
    workflow =
      make(ctx, "watch_site", %{
        "address" => @public,
        "how_often" => "day",
        "timezone" => "Asia/Tokyo"
      })

    now = ~U[2026-12-09 10:00:00Z]

    assert {next, "Asia/Tokyo"} = MishkaAutomation.Template.Page.Try.next_start(workflow, now)
    assert DateTime.to_naive(next) == ~N[2026-12-10 02:00:00]
    assert MishkaAutomation.Template.Page.Try.next_start(make(ctx, "check_addresses"), now) == nil
  end
end
