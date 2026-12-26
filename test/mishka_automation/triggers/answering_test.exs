# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Triggers.AnsweringTest do
  @moduledoc """
  What a workflow that answers a CMS event may hold (`MishkaAutomation.Triggers.Answering`): what is
  refused says its reason at the step or the start it is about, in the Audit and at a publish, and
  a second workflow on the same event is refused at a publish, a switch-on and a resume.
  """

  # The taps, the compiled events and the settings cache are every test's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.{AnswerDesk, BlogDesk}
  alias MishkaAutomation.Triggers.{Answering, Taps}
  alias MishkaAutomation.Workflow.Draft
  alias MishkaAutomation.Workflow.Trigger
  alias MishkaAutomation.Workflow.Trigger.Event
  alias MishkaAutomationWeb.Triggers.Words

  @before "blog:post:before_publish"
  @price "probe_shop:price:asked"

  setup do
    BlogDesk.install!()
    AnswerDesk.open!()
  end

  defp step(id, type, settings), do: AnswerDesk.step(id, type, settings)
  defp yes, do: step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})

  defp rules(draft) do
    {:ok, definition} = Draft.definition(draft)

    definition
    |> Answering.findings(nil)
    |> Enum.map(&{&1.rule, &1[:step] || &1[:trigger], &1.level})
    |> Enum.sort()
  end

  defp to_yes(id), do: [%{"from" => id, "to" => "yes"}]

  describe "the settings" do
    test "say it answers because its event does, whatever was typed" do
      assert {:ok, %{delivery: "answer", fallback: "pass", timeout_ms: nil, refusal: nil}} =
               Event.builder(%{"event" => @before})

      assert {:ok, %{delivery: nil, fallback: nil, timeout_ms: nil}} =
               Event.builder(%{
                 "event" => "blog:post:published",
                 "delivery" => "answer",
                 "timeout_ms" => 100,
                 "fallback" => "refuse"
               })
    end

    test "refuse what cannot be" do
      for {typed, field} <- [
            {%{"timeout_ms" => 20}, :timeout_ms},
            {%{"fallback" => "maybe"}, :fallback},
            {%{"fallback" => "refuse"}, :refusal},
            {%{"gather" => true}, :gather},
            {%{"event" => @price, "fallback" => "refuse", "refusal" => "No."}, :fallback}
          ] do
        assert {:error, errors} = Event.builder(Map.merge(%{"event" => @before}, typed))
        assert field in Enum.map(List.wrap(errors), & &1.field), inspect({typed, errors})
      end
    end

    test "name a wait that is too short as the form does" do
      assert {:error, [error]} =
               Trigger.build(%{
                 type: "event",
                 settings: %{"event" => @before, "timeout_ms" => 1}
               })

      assert unmarked(error.message) == "Wait at most (ms) must be at least 50."
    end

    test "are what the Setup asks, and no more" do
      names = fn settings ->
        %{settings: settings, site_id: nil} |> Event.setup_keys() |> Enum.map(& &1[:name])
      end

      assert Enum.sort(names.(%{"event" => @before})) ==
               [:event, :fallback, :only_when, :timeout_ms]

      assert :refusal in names.(%{"event" => @before, "fallback" => "refuse"})
      background = names.(%{"event" => "blog:post:published"})
      assert :own_changes in background and :gather in background
      refute Enum.any?([:delivery, :timeout_ms, :fallback, :refusal], &(&1 in background))
    end
  end

  describe "the Audit" do
    test "finds nothing in the shipped shape" do
      assert rules(AnswerDesk.draft(@before)) == []
    end

    test "refuses a durable workflow, at its start" do
      draft = put_in(AnswerDesk.draft(@before), ["limits", "run_mode"], "durable")
      assert [{"answer_durable", "" <> _start, :error}] = rules(draft)
    end

    test "refuses a step that waits, one that changes something and a slow web call" do
      http =
        &step("call", "http", %{
          "url" => "https://api.example.com",
          "method" => &1,
          "timeout_ms" => &2
        })

      for {step, rule} <- [
            {step("nap", "delay", %{"seconds" => 1}), "answer_waits"},
            {http.("post", 100), "answer_changes"},
            {http.("get", 30_000), "answer_web"}
          ] do
        draft = AnswerDesk.draft(@before, %{}, [step, yes()], to_yes(step["id"]))
        assert {rule, step["id"], :error} in rules(draft), inspect({rule, rules(draft)})
      end

      quick = AnswerDesk.draft(@before, %{}, [http.("get", 100), yes()], to_yes("call"))
      refute Enum.any?(rules(quick), &(elem(&1, 0) in ["answer_changes", "answer_web"]))
    end

    test "refuses a path with no answer and an answer that does not say yes or no" do
      word =
        step("word", "condition", %{
          "rules" => [%{"path" => "input.title", "op" => "eq", "value" => "x"}]
        })

      only_true = [%{"from" => "word", "to" => "yes", "on" => "true"}]

      assert {"answer_none", "word", :error} in rules(
               AnswerDesk.draft(@before, %{}, [word, yes()], only_true)
             )

      odd = step("odd", "flow.answer", %{"values" => %{"ok" => "yes"}})
      assert rules(AnswerDesk.draft(@before, %{}, [odd], [])) == [{"answer_says", "odd", :error}]
      assert rules(AnswerDesk.draft(@price, %{}, [odd], [])) == [{"answer_says", "odd", :error}]
    end

    test "refuses a longer wait than the site lets an action have" do
      assert [{"answer_time", "" <> _start, :error}] =
               rules(AnswerDesk.draft(@before, %{"timeout_ms" => 4_000}))
    end
  end

  describe "a site" do
    test "publishes no workflow the Audit refuses" do
      ctx = AnswerDesk.site!(AnswerDesk.draft(@before))
      odd = step("odd", "flow.answer", %{"values" => %{"ok" => "yes"}})
      other = made(ctx, AnswerDesk.draft(@price, %{}, [odd], []))

      assert {:error, error} = MishkaAutomation.publish_workflow(other, %{}, opts(ctx))
      assert unmarked(Exception.message(error)) =~ "The event asks for price"
    end

    test "has one workflow for an event: a second is refused until the first is paused, and then the first may not come back" do
      ctx = AnswerDesk.site!(AnswerDesk.draft(@before))
      second = made(ctx, put_in(AnswerDesk.draft(@before), ["meta", "name"], "The second"))

      assert {:error, error} = MishkaAutomation.publish_workflow(second, %{}, opts(ctx))

      assert unmarked(Exception.message(error)) =~
               "Another workflow already answers this event: Banned words"

      first = MishkaAutomation.pause_workflow!(ctx.workflow, opts(ctx))
      assert {:ok, _live} = MishkaAutomation.publish_workflow(second, %{}, opts(ctx))

      assert {:error, error} = MishkaAutomation.resume_workflow(first, opts(ctx))
      assert unmarked(Exception.message(error)) =~ "already answers this event: The second"
    end

    test "names the workflow that answers already only to a person who may see it" do
      ctx = AnswerDesk.site!(AnswerDesk.draft(@before))
      triggers = Answering.triggers(ctx.site.id, nil)

      outsider =
        create_user_with_permissions!(["admin:dashboard:automation:workflow"],
          site_id: ctx.site.id
        )

      told = fn viewer ->
        assert [%{rule: "answer_twice", level: :error, message: message}] =
                 Answering.twice([@before], triggers, nil, viewer)

        unmarked(message)
      end

      assert told.(ctx.admin) =~ "already answers this event: Banned words"
      assert told.(outsider) =~ "one of a project you do not see"
      refute told.(outsider) =~ "Banned words"

      assert Answering.twice([@before], triggers, ctx.workflow.id, ctx.admin) == []
      assert Answering.twice([@price], triggers, nil, ctx.admin) == []
    end

    test "adds an answering trigger beside the builder's only to a memory workflow" do
      ctx = live_workflow()

      assert {:error, error} =
               MishkaAutomation.add_trigger(
                 %{workflow_id: ctx.workflow.id, type: "event", settings: %{"event" => @before}},
                 opts(ctx)
               )

      assert unmarked(Exception.message(error)) =~ "switch this workflow to memory"
    end

    test "that got two at the same moment asks the older one, and the other's card says so" do
      ctx = AnswerDesk.site!(AnswerDesk.draft(@before))
      price = step("say", "flow.answer", %{"values" => %{"price" => "7"}})
      other = AnswerDesk.publish!(ctx, AnswerDesk.draft(@price, %{}, [price], []))
      [first] = MishkaAutomation.list_triggers!(ctx.workflow.id, opts(ctx))
      [second] = MishkaAutomation.list_triggers!(other.id, opts(ctx))

      # What two publishes at the same moment leave: both live, on one event.
      younger =
        Ash.Seed.update!(second, %{
          settings: first.settings,
          inserted_at: DateTime.add(first.inserted_at, 1)
        })

      Taps.sync(ctx.site.id)
      :sys.get_state(Taps)

      assert Taps.answering(@before, ctx.site.id).trigger_id == first.id
      assert Words.not_asked(first) == nil
      assert Words.not_asked(younger) =~ "Another workflow answers this event first"
    end
  end

  defp made(ctx, draft),
    do:
      create_workflow!(
        name: draft["meta"]["name"],
        project_id: ctx.project.id,
        draft: draft,
        actor: ctx.admin,
        tenant: ctx.site.id
      )
end
