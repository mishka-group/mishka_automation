# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.StepTypes.SendEmailTest do
  @moduledoc """
  "Send an email" (`cms.send_email`, #156): a step fills its email from the run and hands it to the
  outbox, which sends it once through the site's provider (`MishkaCmsCore.Mail`) with the step's
  key; its output says what it made; a sandbox run writes it down and sends nothing.
  """
  # The job queue is every test's.
  use MishkaAutomation.Test.Case, async: false

  require Ash.Query

  alias MishkaAutomation.{Plugins, Run}
  alias MishkaAutomation.StepType.SendEmail
  alias MishkaCmsCore.Mail.Delivery

  setup :automation_site

  @step %{
    "id" => "mail",
    "group" => "g",
    "type" => "cms.send_email",
    "name" => "Mail",
    "settings" => %{
      "to" => "{{input.email}}",
      "subject" => "Welcome, {{input.name}}",
      "body" => "Hello <b>{{input.name}}</b>\n\nSee you."
    }
  }

  defp run!(ctx, attrs) do
    draft = %{
      "meta" => %{"name" => "Mail"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [@step]
    }

    # A step that reaches outside waits for a person below level 4 (`MishkaAutomation.Trust.Gate`).
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    run = start_run!(Map.put(attrs, :workflow_id, workflow.id), opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  defp sent(ctx) do
    Delivery
    |> Ash.Query.filter(purpose == "automation_step")
    |> Ash.read!(authorize?: false, tenant: ctx.site.id)
  end

  test "is a core step type that reaches outside, once through the outbox" do
    assert {:ok, SendEmail} = Plugins.fetch(:step_types, "cms.send_email")
    assert %{kind: :tool, effect: :outside, repeat: :ours} = Plugins.values(SendEmail)
    assert {:error, _} = SendEmail.Settings.builder(%{"to" => "a@b.c", "subject" => "s"})
  end

  test "sends one email through the site's provider and says what it made", ctx do
    run = run!(ctx, %{input: %{"email" => "ana@example.org", "name" => "Ana"}})

    assert run.state == :succeeded
    output = run.data["steps"]["mail"]["output"]
    assert output["to"] == "ana@example.org"
    assert output["subject"] == "Welcome, Ana"
    assert [%{"text" => "An email was sent to ana@example.org"}] = output["made"]

    assert [email] = sent(ctx)
    assert email.recipient == "ana@example.org"
    assert email.subject == "Welcome, Ana"
    assert {email.about_resource, email.about_id} == {to_string(Run), run.id}
    assert email.user_id == ctx.admin.id
  end

  test "the email's HTML escapes the run's values" do
    assert MishkaAutomation.Helpers.Email.paragraphs("Hello <b>Ana</b>\n\nSee you.") ==
             "<p>Hello &lt;b&gt;Ana&lt;/b&gt;</p><p>See you.</p>"
  end

  @tag :capture_log
  test "an address the run does not have fails the step and sends nothing", ctx do
    run = run!(ctx, %{input: %{"name" => "Ana"}})

    assert run.state == :failed
    assert sent(ctx) == []
  end

  test "in the sandbox it is written down and sends nothing", ctx do
    run = run!(ctx, %{sandbox: true, input: %{"email" => "ana@example.org", "name" => "Ana"}})

    assert run.state == :succeeded
    [step_run] = step_runs(run, opts(ctx))
    assert step_run.recorded
    assert step_run.output["would"]["to"] == "ana@example.org"
    assert sent(ctx) == []
  end
end
