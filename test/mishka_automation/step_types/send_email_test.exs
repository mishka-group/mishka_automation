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

  import MishkaCmsCore.Localized, only: [unmark: 1]

  alias MishkaAutomation.{API, Effect, Plugins, Run, StepRun}
  alias MishkaAutomation.Hooks.{EmailNoProvider, EmailRefused}
  alias MishkaAutomation.Settings.SiteLimits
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

  # The factory's people have not confirmed their address.
  defp confirmed!(user), do: Ash.Seed.update!(user, %{confirmed_at: DateTime.utc_now()})

  # `since` is what happens between the publish and the start.
  defp run!(ctx, attrs, to \\ "{{input.email}}", since \\ fn -> :ok end) do
    draft = %{
      "meta" => %{"name" => "Mail"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "g", "name" => "g"}],
      "steps" => [put_in(@step, ["settings", "to"], to)]
    }

    # A step that reaches outside waits for a person below level 4 (`MishkaAutomation.Trust.Gate`).
    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx))
      |> at_level!(4)

    since.()
    run = start_run!(Map.put(attrs, :workflow_id, workflow.id), opts(ctx))
    drain()
    Ash.get!(Run, run.id, opts(ctx))
  end

  describe "words from outside" do
    setup ctx do
      confirmed!(ctx.admin)
      Swoosh.TestAssertions.set_swoosh_global()
    end

    @words ~s|<a href="https://evil.test">press</a> <img src="https://evil.test/b.png"> ![c](https://evil.test/c.png)|

    defp mail!(ctx, to, words \\ {:outside, "Nina"}) do
      draft = %{
        "meta" => %{"name" => "Mail"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "g", "name" => "g"}],
        "steps" => [
          put_in(@step, ["settings"], %{
            "to" => to,
            "subject" => "A form",
            "body" => "Look:\n\n{{input.text}}"
          })
        ]
      }

      workflow =
        %{project_id: ctx.project.id, draft: draft}
        |> published_workflow!(opts(ctx))
        |> at_level!(4)

      input = %{"text" => @words, "email" => "nina@example.org"}
      {:ok, run} = API.start_run(ctx.site.id, ctx.admin, workflow.id, input, words: words)
      drain()
      Ash.get!(Run, run.id, opts(ctx))
    end

    test "go by the level to people of the site, and ask before any address", ctx do
      assert mail!(ctx, "starter").state == :succeeded
      assert mail!(ctx, "user:" <> ctx.admin.id).state == :succeeded
      assert [_one, _two] = sent(ctx)

      assert mail!(ctx, "ana@example.org").state == :waiting
      assert mail!(ctx, "{{input.email}}").state == :waiting
      assert mail!(ctx, "starter, ana@example.org").state == :waiting
      assert [_one, _two] = sent(ctx)
    end

    test "ask before the site's own people too, when the site says so", ctx do
      {:ok, _on} = Settings.put(SiteLimits.own_mail_key(), true, site_id: ctx.site.id)
      assert mail!(ctx, "starter").state == :waiting
      assert mail!(ctx, "starter", nil).state == :succeeded
    end

    test "stand under a line that says whose they are, as text with no link and no picture",
         ctx do
      mail!(ctx, "starter")
      assert_received {:email, %{subject: "A form", html_body: html, text_body: text}}

      assert unmark(text) =~ ~s(Part of this email was written by somebody outside the site)
      assert text =~ "Nina"
      assert text =~ @words

      page = LazyHTML.from_fragment(html)
      assert LazyHTML.text(page) =~ @words
      for tag <- ["a", "img"], do: assert(page |> LazyHTML.query(tag) |> Enum.empty?())
    end

    test "leave an email of the site's own words as it was written", ctx do
      mail!(ctx, "starter", nil)
      assert_received {:email, %{subject: "A form", text_body: text}}
      refute text =~ "outside the site"
    end

    test "reach no person who is not staff, and the step counts them", ctx do
      visitor = confirmed!(create_user!(site_id: ctx.site.id))
      to = "starter, user:" <> visitor.id

      run = mail!(ctx, to)
      assert [%{recipient: recipient}] = sent(ctx)
      assert recipient == to_string(ctx.admin.email)

      assert run.data["steps"]["mail"]["output"]["made"] |> List.last() |> Map.get("text") =~
               "words from outside go only to staff"

      run = mail!(ctx, "user:" <> visitor.id)
      assert run.state == :failed
      assert run.error =~ "words from outside go only to them"

      assert mail!(ctx, to, nil).state == :succeeded
      assert length(sent(ctx)) == 3
    end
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

  describe "people instead of an address" do
    defp member!(ctx, role) do
      user = confirmed!(create_user!(site_id: ctx.site.id))

      Ash.Seed.seed!(MishkaAutomation.ProjectMember, %{
        site_id: ctx.site.id,
        project_id: ctx.project.id,
        user_id: user.id,
        role: role,
        may_answer: true
      })

      user
    end

    defp recipients(ctx), do: ctx |> sent() |> Enum.map(&to_string(&1.recipient)) |> Enum.sort()
    defp emails(people), do: people |> Enum.map(&to_string(&1.email)) |> Enum.sort()

    defp lines(run, ctx) do
      [%{output: %{"made" => made}}] = step_runs(run, opts(ctx))
      Enum.map(made, & &1["text"])
    end

    test "one email for each person, a role's members and who started the run, once each", ctx do
      confirmed!(ctx.admin)
      [editor, publisher] = for role <- [:editor, :publisher], do: member!(ctx, role)
      _viewer = member!(ctx, :viewer)
      to = "starter, user:#{editor.id}, role:editor"

      run = run!(ctx, %{input: %{"name" => "Ana"}}, to)

      assert run.state == :succeeded
      assert recipients(ctx) == emails([ctx.admin, editor, publisher])

      assert run |> lines(ctx) |> Enum.sort() ==
               Enum.map(emails([ctx.admin, editor, publisher]), &"An email was sent to #{&1}")
    end

    test "one with no confirmed address, or of another site, is left out and the line says so",
         ctx do
      mate = confirmed!(create_user!(site_id: ctx.site.id))
      stranger = confirmed!(create_user!(site_id: create_site!().id))
      unsure = create_user!(site_id: ctx.site.id)
      to = Enum.map_join([mate, stranger, unsure], ", ", &("user:" <> &1.id))

      run = run!(ctx, %{input: %{"name" => "Ana"}}, to)

      assert recipients(ctx) == emails([mate])

      assert [sent, left_out] = lines(run, ctx)
      assert sent == "An email was sent to #{mate.email}"
      assert unmarked(left_out) =~ "2 people it names got no email"
    end

    test "a master gets it, and no page of the site says their address", ctx do
      boss = confirmed!(create_user!())
      run = run!(ctx, %{input: %{"name" => "Ana"}}, "user:" <> boss.id)

      assert recipients(ctx) == emails([boss])
      assert lines(run, ctx) == ["An email was sent to a master"]
      [step_run] = step_runs(run, opts(ctx))
      refute inspect(step_run.output) =~ to_string(boss.email)
    end

    @tag :capture_log
    test "nobody left since the publish fails the step and sends nothing", ctx do
      mate = confirmed!(create_user!(site_id: ctx.site.id))
      gone = fn -> Ash.Seed.update!(mate, %{confirmed_at: nil}) end
      run = run!(ctx, %{input: %{"name" => "Ana"}}, "user:" <> mate.id, gone)

      assert run.state == :failed
      assert run.error =~ "Nobody it names has a confirmed address on this site"
      assert sent(ctx) == []
    end

    @tag :capture_log
    test "a value of the run is an address, never a name", ctx do
      run = run!(ctx, %{input: %{"email" => "role:editor", "name" => "Ana"}})

      assert run.state == :failed
      assert sent(ctx) == []
    end

    test "a refused email writes its own line and leaves the others", ctx do
      mates = for _one <- 1..2, do: confirmed!(create_user!(site_id: ctx.site.id))

      run =
        run!(ctx, %{input: %{"name" => "Ana"}}, Enum.map_join(mates, ",", &("user:" <> &1.id)))

      [first, second] = Enum.sort_by(sent(ctx), &to_string(&1.recipient))

      answer = %{delivery_id: second.id, site_id: ctx.site.id, purpose: "automation_step"}

      assert {:reply, _} =
               EmailRefused.call(Map.put(answer, :reason, {422, %{"message" => "Full"}}))

      assert lines(run, ctx) == [
               "An email was sent to #{first.recipient}",
               "The email to #{second.recipient} was not sent: 422: Full"
             ]
    end

    test "a name nobody could have is refused before a run" do
      settings = fn to ->
        {:ok, built} = SendEmail.Settings.builder(%{"to" => to, "subject" => "s", "body" => "b"})
        SendEmail.check_settings(built)
      end

      for to <- ["starter", "role:editor", "user:" <> Ash.UUID.generate(), "a@b.example"],
          do: assert(settings.(to) == :ok)

      for to <- ["role:king", "user:ana", "permission:admin"],
          do: assert({:error, _sentence} = settings.(to))
    end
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
