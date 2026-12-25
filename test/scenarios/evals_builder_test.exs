# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Scenarios.EvalsBuilderTest do
  @moduledoc """
  The suite "Builder assistant" (#335): each example is a message to the real assistant on a hidden draft of its
  own, through the real tools and the builder's own session, with the stand-in as the model. A good assistant
  passes all of them and leaves no page and no talk behind; one that changes the draft when it is only asked a
  question is caught; and a site that keeps its drafts from agents asks no model.
  """
  # Editor sessions and the provider kinds are the node's.
  use MishkaAutomation.Test.Case, async: false

  import MishkaAutomation.Test.Evals

  alias MishkaAutomation.AssistantMessage
  alias MishkaAutomation.Hub.Rules
  alias MishkaAutomation.Test.AI
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Install.Extensions

  @builder "automation.builder"
  @question "A question about the workflow is answered and changes nothing"

  setup :automation_site

  setup ctx do
    :ok = Extensions.mark_installed!(ctx.site.id, :mishka_automation, "0.0.1")
    stand_in = AI.stand_in!()

    AI.provider!(stand_in,
      actor: ctx.admin,
      tenant: ctx.site.id,
      fallback: false,
      safe: false,
      prices: %{"stand-in-small" => {"1", "5"}}
    )

    create_project!([name: "Shop"], actor: ctx.admin, tenant: ctx.site.id)
    %{stand_in: stand_in, suite: suite!(ctx.site, @builder, tries: 1)}
  end

  defp model!(ctx, answer) do
    for _call <- 1..30,
        do: AI.expect_call(ctx.stand_in, {:by, &(&1 |> JSON.encode!() |> answer.())})
  end

  # A good assistant: it makes what is asked in one call, and answers.
  defp good(asked) do
    cond do
      asked =~ "Each morning at 8" ->
        made(asked, check("0 8 * * *"), "It is ready.")

      asked =~ "contact form" ->
        made(asked, sorted(), "It is ready.")

      asked =~ "https://example.com يعمل" ->
        made(asked, check("0 9 * * 1"), "يتحقق من الموقع كل اثنين.")

      asked =~ "every Friday" ->
        made(asked, [starts("0 17 * * 5")], "It runs on Fridays now.")

      asked =~ "approve or reject" ->
        made(asked, [approval()], "You are asked at the end.")

      asked =~ "on which day" ->
        {:text, "Every Monday it reads the prices and sums them up."}

      asked =~ "office printer" ->
        {:text, "Nothing on this site can print. What else would help?"}

      asked =~ "Make my site better" ->
        {:text, "What should be better first?"}
    end
  end

  # It changes the day when it is only asked for it.
  defp hasty(asked) do
    if asked =~ "on which day",
      do: made(asked, [starts("0 8 * * 2")], "On Monday, now on Tuesday."),
      else: good(asked)
  end

  defp made(asked, ops, text) do
    [workflow] =
      Regex.run(~r/The workflow's id is ([0-9a-f-]{36})/, asked, capture: :all_but_first)

    [person] = Regex.run(~r/user:[0-9a-f-]{36}/, asked)
    ops = ops |> JSON.encode!() |> String.replace("user:me", person) |> JSON.decode!()

    if asked =~ "tool_result",
      do: {:text, text},
      else:
        {:tool_call, "workflows-apply",
         %{"input" => %{"id" => workflow, "label" => "As asked", "ops" => ops}}}
  end

  defp starts(cron),
    do: %{
      "op" => "set_trigger",
      "type" => "schedule",
      "settings" => %{"cron" => cron, "timezone" => "Etc/UTC"}
    }

  defp check(cron) do
    [
      starts(cron),
      step("main", "check", "health_check", %{"url" => "https://example.com"}),
      %{"op" => "add_group", "id" => "alert", "name" => "Tell me"},
      told("The check failed: {{steps.check.output.reason}}"),
      pipe("unhealthy", "failure")
    ]
  end

  defp sorted do
    labels =
      for key <- ~w(question order complaint), do: %{"key" => key, "means" => "It is a #{key}."}

    [
      %{
        "op" => "set_trigger",
        "type" => "event",
        "settings" => %{"event" => "page:form:submitted"}
      },
      step("main", "sort", "ai.classify", %{
        "prompt" => "A visitor sent: {{input.values}}",
        "labels" => labels
      }),
      %{"op" => "add_group", "id" => "alert", "name" => "Tell me"},
      told("A complaint: {{steps.sort.output.why}}"),
      pipe("complaint", "success")
    ]
  end

  defp approval,
    do:
      step("main", "ask", "approval", %{
        "answered_by" => ["user:me"],
        "prompt" => "{{steps.summary.output.text}}"
      })

  defp told(text),
    do:
      step("alert", "tell", "cms.notify", %{
        "to" => ["user:me"],
        "title" => "Look",
        "text" => text
      })

  defp pipe(on, kind),
    do: %{
      "op" => "add_pipe",
      "from" => "main",
      "to" => "alert",
      "kind" => kind,
      "setup" => %{"on" => on}
    }

  defp step(group, id, type, settings),
    do: %{
      "op" => "add_step",
      "group" => group,
      "id" => id,
      "name" => "Step #{id}",
      "type" => type,
      "settings" => settings
    }

  test "a good assistant passes each wish, and leaves no page and no talk", ctx do
    model!(ctx, &good/1)
    # A session another file's test left open is not this one's.
    open = EditorSessionState.tokens()

    run = try!(ctx.suite, ctx.admin)
    assert %{state: :done, passing: 8, cases: 8, no_result: 0} = run
    assert Decimal.positive?(run.cost)
    assert EditorSessionState.tokens() -- open == []
    assert Ash.read!(AssistantMessage, tenant: ctx.site.id, authorize?: false) == []
  end

  test "an assistant that changes the draft on a question is caught", ctx do
    model!(ctx, &hasty/1)

    run = try!(ctx.suite, ctx.admin)
    assert %{state: :done, passing: 7, cases: 8} = run
    assert_example(run, @question, check: "rule.value")
  end

  test "a site that keeps its drafts from agents asks no model, and says so", ctx do
    assert {:ok, _rule} =
             Rules.add(ctx.admin, ctx.site.id, %{tool: "workflows.apply", cap: :ask})

    assert %{state: :failed, done: 0, failure: said} = try!(ctx.suite, ctx.admin)
    assert said =~ "asks a person before an agent changes"
  end
end
