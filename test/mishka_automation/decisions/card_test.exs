# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Plugins.PaymentCards do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Decisions.CardTest.Payment]}}
end

defmodule MishkaAutomation.Decisions.CardTest do
  # One test registers a card class plugin, which rebuilds a global event.
  use MishkaAutomation.DataCase, async: false

  alias MishkaAutomation.{CardClasses, Plugins}
  alias MishkaAutomation.Test.Engine
  alias MishkaCmsCore.Test.Installer

  defmodule Payment do
    @behaviour MishkaAutomation.CardClass
    def key, do: "test.payment"
    def label, do: "Payment"
    def summary, do: "Money leaves the site."
    def settings, do: nil
    def tone, do: :rose
    def confirm, do: %{title: "Send this payment?", ok: "Yes, pay"}
    def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &(&1.key == "http"))
  end

  @workflow "admin:dashboard:automation:workflow"

  setup do
    site = create_site!()
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    project = MishkaAutomation.create_project!(%{name: "Content"}, actor: admin, tenant: site.id)
    runner = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: runner.id, role: :runner},
      actor: admin,
      tenant: site.id
    )

    %{site: site, admin: admin, project: project, runner: runner}
  end

  defp opts(ctx, actor), do: [actor: actor, tenant: ctx.site.id]

  defp card!(ctx, steps, paths, limits \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Cards"},
      "trigger" => %{"type" => "manual"},
      "limits" => limits,
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> MishkaAutomation.create_workflow!(opts(ctx, ctx.admin))
      |> MishkaAutomation.publish_workflow!(opts(ctx, ctx.admin))

    run = MishkaAutomation.start_run!(%{workflow_id: workflow.id}, opts(ctx, ctx.runner))
    Engine.drain()

    MishkaAutomation.list_waits!(opts(ctx, ctx.admin))
    |> Enum.find(&(&1.run_id == run.id and &1.state == :open))
  end

  defp ask(id, type \\ "approval", settings \\ %{}),
    do: %{
      "id" => id,
      "type" => type,
      "name" => "Approve " <> id,
      "settings" =>
        Map.merge(%{"prompt" => "Send it?", "answered_by" => ["role:publisher"]}, settings)
    }

  defp check(id),
    do: %{
      "id" => id,
      "type" => "condition",
      "name" => "Check " <> id,
      "settings" => %{"rules" => [%{"path" => "input.topic", "op" => "eq", "value" => "x"}]}
    }

  defp http(id),
    do: %{
      "id" => id,
      "type" => "http",
      "name" => "Send " <> id,
      "settings" => %{"url" => "http://93.184.215.14/hook", "method" => "POST"}
    }

  test "the core classes follow the effect of the steps after the card" do
    out = %{key: "http", effect: :outside}
    permanent = %{key: "pay", effect: :permanent}
    publish = %{key: "post", effect: :undoable, publishes: true}
    own = %{key: "note", effect: :none}

    assert CardClasses.classify(%{step: %{type: "question"}, after: [permanent]}) == "ask"
    assert CardClasses.classify(%{step: %{type: "approval"}, after: [out, permanent]}) == "risk"
    assert CardClasses.classify(%{step: %{type: "approval"}, after: [publish, out]}) == "out"
    assert CardClasses.classify(%{step: %{type: "approval"}, after: [own, publish]}) == "pub"
    assert CardClasses.classify(%{step: %{type: "approval"}, after: [own]}) == "out"
    assert CardClasses.classify(%{step: %{type: "approval"}, after: [own]}, "risk") == "risk"
    assert CardClasses.classify(%{step: %{type: "approval"}, after: [own]}, "nope") == "out"
  end

  test "a card is classed, titled and given its next steps when its wait opens", ctx do
    wait =
      card!(ctx, [check("first"), ask("ask"), http("send"), ask("again"), http("late")], [
        %{"from" => "first", "to" => "ask", "on" => "false"},
        %{"from" => "ask", "to" => "send", "on" => "approved"},
        %{"from" => "send", "to" => "again"},
        %{"from" => "again", "to" => "late", "on" => "approved"}
      ])

    assert wait.card_class == "out"
    assert wait.title == "Approve ask"
    assert wait.asked == ["role:publisher"]
    assert wait.decision["subject"] == "Send it?"
    assert [%{"text" => "Send send", "effect" => "outside"}] = wait.decision["next"]
    assert [%{"id" => "first"}] = wait.decision["back_to"]
    assert wait.decision["why"] =~ "level"
    assert wait.decision["step_number"] == 2
    assert wait.remind_at
  end

  test "a card ends after the site's hours unless the workflow or the step says", ctx do
    site_card = card!(ctx, [ask("ask")], [])
    workflow_card = card!(ctx, [ask("ask")], [], %{"card_hours" => 2})

    step_card =
      card!(ctx, [ask("ask", "approval", %{"timeout_hours" => 5})], [], %{"card_hours" => 2})

    assert_in_delta DateTime.diff(site_card.until, DateTime.utc_now()), 24 * 3600, 60
    assert_in_delta DateTime.diff(workflow_card.until, DateTime.utc_now()), 2 * 3600, 60
    assert_in_delta DateTime.diff(step_card.until, DateTime.utc_now()), 5 * 3600, 60
    assert site_card.decision["expires_at"] == DateTime.to_iso8601(site_card.until)
  end

  test "a question's card is a Question", ctx do
    form = %{"fields" => [%{"name" => "tag", "type" => "string", "label" => "Tag"}]}

    wait = card!(ctx, [ask("pick", "question", %{"form" => form, "on_timeout" => "reject"})], [])

    assert wait.card_class == "ask"
  end

  test "an extension's class wins for the steps it claims", ctx do
    :ok =
      Installer.register!(
        MishkaAutomation.Test.Plugins.PaymentCards,
        Plugins.event(:card_classes)
      )

    wait =
      card!(ctx, [ask("ask"), http("send")], [
        %{"from" => "ask", "to" => "send", "on" => "approved"}
      ])

    assert wait.card_class == "test.payment"
    assert CardClasses.fetch("test.payment") == Payment
    assert CardClasses.fetch("gone") == MishkaAutomation.CardClasses.Out
  end
end
