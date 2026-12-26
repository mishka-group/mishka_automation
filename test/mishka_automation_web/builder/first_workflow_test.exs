# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.FirstWorkflowTest do
  @moduledoc """
  A person's first workflow from one sentence, "when a post is published, ask me first, then email me",
  that starts on the event asked before instead: the form, the draft, the Audit's first button, the
  publish.
  """
  # serve_localhost!/1 caches the master site, and the stand-in blog is every test's.
  use MishkaAutomation.ConnCase, async: false

  import MishkaAutomation.Test.EditorSession
  import MishkaCmsCore.Test.Admin
  import MishkaCmsCore.Test.Text

  alias MishkaAutomation.{Scope, Workflow}
  alias MishkaAutomation.Test.{AI, AnswerDesk, AssistantPage, BlogDesk}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @form "[id^=new-workflow-form] form"
  @before "blog:post:before_publish"
  @published "blog:post:published"
  @wish "When a blog post is published, ask me first, and then send an email to me."
  @once "Start once a blog post is published instead"

  setup :serve_localhost!

  setup %{site: site} do
    BlogDesk.install!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    AnswerDesk.memory!(site.id)
    master = create_admin("first-master@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)
    AI.provider!(AI.stand_in!(), opts)
    on_exit(&AssistantPage.close_all/0)
    %{admin: admin, master: master, project: project, opts: opts}
  end

  defp open(person, path) do
    {:ok, view, _html} = build_conn_for_host() |> log_in(person) |> live(path)
    render_async(view)
    view
  end

  defp described(view, ctx) do
    answers = %{
      "start_with" => "describe",
      "name" => "Tell me of a post",
      "wish" => @wish,
      "project_id" => ctx.project.id,
      "trigger_type" => "event"
    }

    form = form(view, @form)
    render_change(form, %{"form" => answers, "_target" => ["form", "wish"]})
    render_submit(form(view, @form), %{"form" => Map.put(answers, "event", @before)})
    Workflow |> Ash.Query.filter_input(%{name: answers["name"]}) |> Ash.read_one!(ctx.opts)
  end

  # What the assistant drafted for the newcomer: an approval, then the email.
  defp drafted(workflow, person) do
    me = ["user:" <> person.id]

    ask = %{
      AnswerDesk.step("ask_me", "approval", %{
        "prompt" => "Send the email about {{input.title}}?",
        "answered_by" => me
      })
      | "name" => "Ask me",
        "group" => "start"
    }

    mail = %{
      AnswerDesk.step("email_me", "cms.send_email", %{
        "to" => "owner@example.com",
        "subject" => "A post is out",
        "body" => "{{input.title}} is published."
      })
      | "name" => "Email me",
        "group" => "start"
    }

    draft =
      workflow.draft
      |> Map.merge(%{
        "groups" => [%{"key" => "start", "name" => "Start"}],
        "steps" => [ask, mail]
      })

    {:ok, saved} = Scope.update(workflow, :save_draft, %{draft: draft}, person)
    saved
  end

  # The Audit keeps one newer read waiting behind the running one, so the second wait is for that.
  defp audit(view) do
    render_hook(view, "set_rail_tab", %{"tab" => "audit"})
    render_async(view)
    view |> render_async() |> unmarked()
  end

  for who <- [:admin, :master] do
    test "one sentence and the start it sounds like: a #{who} presses the Audit's first button and can publish",
         ctx do
      person = ctx[unquote(who)]

      workflow =
        person |> open("/admin/dashboard/automation/workflows?new=describe") |> described(ctx)

      assert workflow.draft["meta"]["description"] == @wish
      assert [%{"settings" => %{"event" => @before}}] = workflow.draft["triggers"]

      workflow = drafted(workflow, person)
      view = open(person, Routes.builder_path(workflow.id))
      read = audit(view)
      assert read =~ @once
      refute read =~ "Run it in memory"

      buttons =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("button[phx-click=audit_fix]")

      assert buttons |> Enum.at(0) |> LazyHTML.text() |> unmarked() |> String.trim() == @once

      [start] = LazyHTML.attribute(Enum.at(buttons, 0), "phx-value-targets")

      render_hook(view, "audit_fix", %{
        "rule" => "answer_start",
        "fix" => "after",
        "targets" => start
      })

      read = audit(view)
      refute read =~ @once
      refute read =~ "This start leaves no time to wait"
      refute read =~ "Waits while an action waits for it"
      written!(workflow)

      saved = Ash.get!(Workflow, workflow.id, action: :read_any, actor: person)
      assert [%{"settings" => settings}] = saved.draft["triggers"]
      assert settings["event"] == @published

      texts =
        for step <- saved.draft["steps"],
            do: step["settings"]["prompt"] || step["settings"]["body"]

      assert texts == [
               "Send the email about {{input.post.title}}?",
               "{{input.post.title}} is published."
             ]

      assert {:ok, %{state: :active}} = Scope.update(saved, :publish, %{}, person)

      render_hook(view, "undo", %{})
      assert audit(view) =~ @once
    end
  end
end
