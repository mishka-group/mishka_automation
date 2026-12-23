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

  alias MishkaAutomation.{Effect, Plugins, Run, StepRun}
  alias MishkaAutomation.Hooks.{EmailNoProvider, EmailRefused}
  alias MishkaAutomation.StepType.SendEmail
  alias MishkaCmsCore.Mail.Delivery
  alias MishkaCmsCore.Settings

  defmodule Stopped do
    @moduledoc false
    def call(data), do: {:reply, Map.put(data, :suppress, true)}
  end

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
    assert [%{"text" => "The email to ana@example.org is waiting to be sent"}] = output["made"]
    assert line(run, ctx) == "An email was sent to ana@example.org"

    assert [email] = sent(ctx)
    assert email.recipient == "ana@example.org"
    assert email.subject == "Welcome, Ana"
    [step_run] = step_runs(run, opts(ctx))
    assert {email.about_resource, email.about_id} == {to_string(StepRun), step_run.id}
    assert email.user_id == ctx.admin.id
  end

  # What the run's page lists under "What it produced".
  defp line(run, ctx) do
    [%{output: %{"made" => [%{"text" => text}]}}] = step_runs(run, opts(ctx))
    text
  end

  @tag :capture_log
  test "with no mail provider it waits while it is tried again, and says why once it gives up",
       ctx do
    {:ok, _none} = Settings.put("mailer.provider", "none", site_id: ctx.site.id)
    run = run!(ctx, %{input: %{"email" => "ana@example.org", "name" => "Ana"}})

    assert run.state == :succeeded
    assert line(run, ctx) == "The email to ana@example.org is waiting to be sent"

    [effect] = Ash.read!(Effect, tenant: ctx.site.id, authorize?: false)
    assert effect.state == :pending

    Phoenix.PubSub.subscribe(MishkaCmsCore.PubSub, "automation:step_run:#{run.id}")

    effect
    |> Ash.Changeset.for_update(
      :fail,
      %{error: %Ash.Error.Changes.InvalidChanges{message: "No email provider is set."}},
      tenant: ctx.site.id,
      authorize?: false
    )
    |> Ash.update!()

    assert line(run, ctx) ==
             "The email to ana@example.org was not sent: No email provider is set."

    assert_received %Phoenix.Socket.Broadcast{event: "say_made"}
  end

  test "a provider that refuses it for good, and one taken away meanwhile, are said", ctx do
    run = run!(ctx, %{input: %{"email" => "ana@example.org", "name" => "Ana"}})
    [email] = sent(ctx)

    answer = %{delivery_id: email.id, site_id: ctx.site.id, purpose: "automation_step"}

    assert {:reply, _} =
             EmailRefused.call(Map.put(answer, :reason, {422, %{"message" => "No such address"}}))

    assert line(run, ctx) == "The email to ana@example.org was not sent: 422: No such address"

    assert {:reply, _} = EmailNoProvider.call(Map.put(answer, :reason, :not_configured))
    assert line(run, ctx) =~ "was not sent: No email provider is set for this site."
  end

  test "a plugin that stopped the email is said", ctx do
    :ok = plug_in("mail:deliver:before", Stopped)
    run = run!(ctx, %{input: %{"email" => "ana@example.org", "name" => "Ana"}})

    assert sent(ctx) == []

    assert line(run, ctx) ==
             "The email to ana@example.org was not sent: A plugin stopped this email."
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
