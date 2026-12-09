# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.Hooks.PaymentCards do
  @moduledoc false
  def call(%{modules: modules} = data),
    do: {:reply, %{data | modules: modules ++ [MishkaAutomation.Decisions.CardTest.Payment]}}
end

defmodule MishkaAutomation.Decisions.CardTest do
  # One test registers a card class plugin, which rebuilds a global event.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.CardClass

  defmodule Payment do
    use MishkaAutomation.CardClass,
      key: "test.payment",
      label: "Payment",
      summary: "Money leaves the site.",
      tone: :rose,
      confirm: %{title: "Send this payment?", ok: "Yes, pay"}

    @impl true
    def claims?(%{after: after_steps}), do: Enum.any?(after_steps, &(&1.key == "http"))
  end

  @workflow "admin:dashboard:automation:workflow"

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    runner = create_user_with_permissions!([@workflow], site_id: site.id)

    MishkaAutomation.add_member!(%{project_id: project.id, user_id: runner.id, role: :runner},
      actor: admin,
      tenant: site.id
    )

    %{runner: runner}
  end

  defp card!(ctx, steps, paths, limits \\ %{}, input \\ %{}) do
    draft = %{
      "meta" => %{"name" => "Cards"},
      "triggers" => [%{"type" => "manual"}],
      "limits" => limits,
      "groups" => Enum.map(steps, &%{"key" => &1["id"], "name" => &1["id"]}),
      "steps" => Enum.map(steps, &Map.put(&1, "group", &1["id"])),
      "pipes" => paths
    }

    workflow =
      %{project_id: ctx.project.id, draft: draft}
      |> published_workflow!(opts(ctx, ctx.admin))

    run = start_run!(%{workflow_id: workflow.id, input: input}, opts(ctx, ctx.runner))
    drain()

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

    assert CardClass.classify(%{step: %{type: "question"}, after: [permanent]}) == "ask"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [out, permanent]}) == "risk"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [publish, out]}) == "pub"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [out, own]}) == "out"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own, publish]}) == "pub"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own]}) == "out"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own]}, "risk") == "risk"
    assert CardClass.classify(%{step: %{type: "approval"}, after: [own]}, "nope") == "out"
  end

  test "a card's time ago reads just now, then minutes, hours, days and the day" do
    now = ~U[2026-11-20 12:00:00Z]
    ago = &MishkaAutomationWeb.Decisions.Parts.ago(DateTime.add(now, -&1), now)

    assert ago.(0) == "just now"
    assert ago.(59) == "just now"
    assert ago.(720) == "12 min ago"
    assert ago.(3 * 3600) == "3 h ago"
    assert ago.(2 * 86_400) == "2 days ago"
    assert ago.(11 * 86_400) == "9 Nov"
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

  test "a run's input card gives the card its words, its look, its evidence and its risk, never its class",
       ctx do
    card = %{
      "title" => "Approve the post \"Hello\"",
      "subject" => "Hello",
      "body" => "A short post.",
      "chips" => ["4 min read"],
      "look" => %{"label" => "Read the draft", "title" => "Draft: Hello", "text" => "Hi."},
      "proof" => [%{"text" => "Links resolve", "value" => "passed", "tone" => "ok"}],
      "risk" => "It will be public on the blog.",
      "card_class" => "pub",
      "unknown" => "dropped"
    }

    wait = card!(ctx, [ask("ask")], [], %{}, %{"card" => card})

    assert wait.title == "Approve the post \"Hello\""
    assert wait.card_class == "out"
    assert wait.decision["subject"] == "Hello"
    assert wait.decision["body"] == "A short post."
    assert wait.decision["chips"] == ["4 min read"]
    assert wait.decision["look"]["title"] == "Draft: Hello"
    assert [%{"text" => "Links resolve", "tone" => "ok"}] = wait.decision["proof"]

    assert MishkaAutomationWeb.Decisions.Parts.risk(wait.decision) ==
             "It will be public on the blog."

    refute Map.has_key?(wait.decision, "unknown")
  end

  test "the steps after a card class it by their own effect and risk class, never by a note",
       ctx do
    strict = fn fields -> Map.merge(check("then"), fields) end
    after_ask = [%{"from" => "ask", "to" => "then", "on" => "approved"}]

    risky = card!(ctx, [ask("ask"), strict.(%{"effect" => "permanent"})], after_ask)
    payment = card!(ctx, [ask("ask"), strict.(%{"risk_class" => "payments"})], after_ask)
    public = card!(ctx, [ask("ask"), strict.(%{"publishes" => true})], after_ask)
    outside = card!(ctx, [ask("ask"), strict.(%{"effect" => "outside"})], after_ask)

    both =
      card!(
        ctx,
        [ask("ask"), strict.(%{"publishes" => true}), http("send")],
        after_ask ++ [%{"from" => "then", "to" => "send"}]
      )

    noted = card!(ctx, [ask("ask"), strict.(%{"note" => "a risky action"})], after_ask)
    plain = card!(ctx, [ask("ask"), check("then")], after_ask)

    assert {risky.card_class, hd(risky.decision["next"])["effect"]} == {"risk", "risky"}

    assert {payment.card_class, hd(payment.decision["next"])["effect"],
            payment.decision["risk_class"]} == {"risk", "risky", "payments"}

    assert {public.card_class, hd(public.decision["next"])["effect"]} == {"pub", "public"}
    assert {outside.card_class, hd(outside.decision["next"])["effect"]} == {"out", "outside"}
    assert both.card_class == "pub"
    assert noted.decision["next"] |> hd() |> Map.get("effect") == "own"
    assert plain.decision["next"] |> hd() |> Map.get("effect") == "own"
    assert is_nil(plain.decision["risk_class"])
  end

  test "a step is never looser than its step type", ctx do
    after_ask = [%{"from" => "ask", "to" => "send", "on" => "approved"}]
    looser = Map.put(http("send"), "effect", "undoable")

    wait = card!(ctx, [ask("ask"), looser], after_ask)

    assert {wait.card_class, hd(wait.decision["next"])["effect"]} == {"out", "outside"}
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
    :ok = plug_in(:card_classes, MishkaAutomation.Test.Hooks.PaymentCards)

    wait =
      card!(ctx, [ask("ask"), http("send")], [
        %{"from" => "ask", "to" => "send", "on" => "approved"}
      ])

    assert wait.card_class == "test.payment"
    assert CardClass.fetch("test.payment") == Payment
    assert CardClass.fetch("gone") == MishkaAutomation.CardClass.Out
  end
end
