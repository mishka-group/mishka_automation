# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Builder.WholeTest do
  @moduledoc """
  The whole draft one `workflows.apply` leaves (`MishkaAutomation.Builder.Whole`, #446): a start that
  nothing leads from is joined, a group left empty is left out or refused, and a
  step that names no group finds its own.
  """
  # Editor sessions are the node's.
  use MishkaAutomation.Test.Case, async: false

  alias MishkaAutomation.Test.WorkflowAgent
  alias MishkaAutomation.Workflow
  alias MishkaCmsCore.Install.Extensions

  setup :automation_site

  setup %{site: site} do
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
  end

  @new %{"triggers" => [%{"type" => "manual"}], "steps" => []}
  @labels [
    %{"key" => "bad_words", "means" => "It has bad words."},
    %{"key" => "clean", "means" => "It has none."}
  ]

  defp workflow!(ctx, draft) do
    workflow =
      create_workflow!(%{name: "Words", project_id: ctx.project.id, draft: draft}, opts(ctx))

    :ok = WorkflowAgent.open!(workflow, ctx.admin)
    workflow
  end

  defp send!(ctx, workflow, ops, extra \\ %{}) do
    input = Map.merge(%{"id" => workflow.id, "label" => "As asked", "ops" => ops}, extra)
    WorkflowAgent.call(ctx.admin, ctx.site.id, "workflows.apply", input)
  end

  defp draft(workflow),
    do: Ash.get!(Workflow, workflow.id, action: :read_any, authorize?: false).draft

  defp pipes(workflow),
    do: for(pipe <- draft(workflow)["pipes"] || [], do: {pipe["from"], pipe["to"], pipe["on"]})

  defp group(id, name), do: %{"op" => "add_group", "id" => id, "name" => name}
  defp pipe(from, to), do: %{"op" => "add_pipe", "from" => from, "to" => to}

  defp wait(id, more \\ %{}),
    do:
      Map.merge(
        %{"op" => "add_step", "type" => "delay", "id" => id, "settings" => %{"seconds" => 5}},
        more
      )

  defp sort(more),
    do:
      Map.merge(
        %{
          "op" => "add_step",
          "type" => "ai.classify",
          "id" => "classify",
          "name" => "Look for bad words",
          "settings" => %{"prompt" => "{{input}}", "labels" => @labels}
        },
        more
      )

  defp on_label(pipe, label),
    do: Map.merge(pipe, %{"kind" => "success", "setup" => %{"on" => label}})

  defp tell(ctx, more),
    do:
      Map.merge(
        %{
          "op" => "add_step",
          "type" => "cms.notify",
          "id" => "notify",
          "name" => "Send the alert",
          "settings" => %{
            "to" => ["user:" <> ctx.admin.id],
            "title" => "Bad words",
            "text" => "A message has bad words."
          }
        },
        more
      )

  # What a cheap model sent for "handle all message from webhooks and see if it has not bad words".
  defp as_first_sent(ctx),
    do: [
      %{"op" => "set_trigger", "type" => "webhook"},
      group("check", "Check the message"),
      sort(%{"group" => "check"}),
      group("alert", "Send the alert"),
      tell(ctx, %{"group" => "alert"}),
      on_label(pipe("check", "alert"), "bad_words")
    ]

  # The same, and the run may end when the message is clean or nobody can tell.
  defp as_meant(ctx) do
    for op <- as_first_sent(ctx),
        do: if(op["id"] == "classify", do: Map.put(op, "ends_on", ["clean", "unsure"]), else: op)
  end

  describe "the start" do
    test "is joined to the one group nothing leads to, and the answer says so", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, landed} = send!(ctx, workflow, as_meant(ctx))

      assert pipes(workflow) == [{"check", "alert", "bad_words"}, {"start", "check", nil}]
      assert [said] = landed["mended"]
      assert said =~ ~s(from "Start" to "Check the message")

      assert MishkaAutomation.Workflow.Draft.lines(draft(workflow)) |> Map.values() == [
               MapSet.new(~w(start check alert))
             ]
    end

    test "joined by the tool is one change, which one undo takes back", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, landed} = send!(ctx, workflow, as_meant(ctx))
      back = %{"id" => workflow.id, "change_id" => landed["change_id"]}
      assert {:ok, _back} = WorkflowAgent.call(ctx.admin, ctx.site.id, "workflows.undo", back)
      assert draft(workflow)["steps"] == []
      assert pipes(workflow) == []
    end

    test "a dry run says what would be mended and keeps nothing", ctx do
      workflow = workflow!(ctx, @new)

      assert {:ok, %{"mended" => [_joined]}} =
               send!(ctx, workflow, as_meant(ctx), %{"dry_run" => true})

      assert draft(workflow)["steps"] == []
    end

    test "with two groups nothing leads to waits for the pipe that says which comes first", ctx do
      workflow = workflow!(ctx, @new)

      ops = [
        group("one", "One"),
        wait("first", %{"group" => "one"}),
        group("two", "Two"),
        wait("second", %{"group" => "two"})
      ]

      assert {:ok, %{"problems" => problems} = landed} = send!(ctx, workflow, ops)
      refute is_map_key(landed, "mended")
      assert pipes(workflow) == []
      assert Enum.any?(problems, &match?(%{"rule" => "unreached", "level" => "error"}, &1))

      assert {:ok, %{"mended" => [_joined]}} = send!(ctx, workflow, [pipe("two", "one")])
      assert pipes(workflow) == [{"two", "one", nil}, {"start", "two", nil}]
    end

    test "a loop back to its first group is no way in", ctx do
      workflow = workflow!(ctx, @new)

      ops = [
        group("try", "Try"),
        wait("first", %{"group" => "try"}),
        group("again", "Again"),
        wait("second", %{"group" => "again"}),
        pipe("try", "again"),
        Map.merge(pipe("again", "try"), %{
          "kind" => "loop",
          "setup" => %{"rounds" => 3, "value" => "steps.first.output.at", "is" => "not_empty"}
        })
      ]

      assert {:ok, _landed} = send!(ctx, workflow, ops)
      assert {"start", "try", nil} in pipes(workflow)
    end

    test "a fault the draft had before is left alone", ctx do
      old = %{
        "triggers" => [%{"type" => "manual"}],
        "groups" => [
          %{"key" => "start", "name" => "Start"},
          %{"key" => "one", "name" => "One"},
          %{"key" => "two", "name" => "Two"}
        ],
        "steps" =>
          for {id, group} <- [{"first", "one"}, {"second", "two"}] do
            %{
              "id" => id,
              "group" => group,
              "type" => "delay",
              "name" => id,
              "settings" => %{"seconds" => 5}
            }
          end
      }

      workflow = workflow!(ctx, old)
      rename = %{"op" => "rename_step", "step" => "first", "name" => "Wait"}
      assert {:ok, landed} = send!(ctx, workflow, [rename])
      refute is_map_key(landed, "mended")
      assert pipes(workflow) == []
    end

    test "a pipe the call itself takes away is not put back", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, _landed} = send!(ctx, workflow, as_meant(ctx))

      [id] =
        for {%{"from" => "start"}, id} <-
              Enum.zip(draft(workflow)["pipes"], draft(workflow)["metadata"]["pipe_ids"]),
            do: id

      assert {:ok, _landed} = send!(ctx, workflow, [%{"op" => "remove_pipe", "pipe" => id}])
      assert pipes(workflow) == [{"check", "alert", "bad_words"}]
    end
  end

  describe "a group with no step" do
    test "that the call adds beside steps and no pipe touches is left out", ctx do
      workflow = workflow!(ctx, @new)
      ops = [group("spare", "Spare"), wait("first")]

      assert {:ok, %{"mended" => [said]}} = send!(ctx, workflow, ops)
      assert said =~ "Spare"
      assert [%{"key" => "start"}] = draft(workflow)["groups"]
    end

    test "that a pipe touches refuses the call with its name", ctx do
      workflow = workflow!(ctx, @new)
      ops = [wait("first"), group("done", "Done"), pipe("start", "done")]

      assert {:failed, refused} = send!(ctx, workflow, ops)
      assert refused =~ "The group done holds no step"
      assert draft(workflow)["steps"] == []
    end

    test "stays when the call adds groups alone, which the next one fills", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, landed} = send!(ctx, workflow, [group("check", "Check")])
      refute is_map_key(landed, "mended")
      assert {:ok, _landed} = send!(ctx, workflow, [wait("first", %{"group" => "check"})])
      assert pipes(workflow) == [{"start", "check", nil}]
    end
  end

  describe "a step that names no group" do
    test "is the first of the start, and the next go after it", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, _landed} = send!(ctx, workflow, [wait("first"), wait("second")])

      assert [%{"id" => "first", "group" => "start"}, %{"id" => "second", "group" => "start"}] =
               draft(workflow)["steps"]
    end

    test "goes where the step it follows is", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, _landed} = send!(ctx, workflow, as_meant(ctx))
      assert {:ok, _landed} = send!(ctx, workflow, [wait("later", %{"after" => "notify"})])
      assert Enum.find(draft(workflow)["steps"], &(&1["id"] == "later"))["group"] == "alert"
    end

    test "is asked for it where more than one group could hold it", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, _landed} = send!(ctx, workflow, as_meant(ctx))
      assert {:failed, refused} = send!(ctx, workflow, [wait("later")])
      assert refused =~ "start, check, alert"
    end
  end

  describe "an outcome of a step that leads nowhere while another leads on" do
    test "refuses the call, which names it and the ways to say what happens then", ctx do
      workflow = workflow!(ctx, @new)
      assert {:error, refused} = send!(ctx, workflow, as_first_sent(ctx))
      assert refused =~ "classify also ends with clean, unsure"
      assert refused =~ "one of kind always" and refused =~ "ends_on"
      assert draft(workflow)["steps"] == []
    end

    test "is no fault with a pipe for it, or one that is always taken", ctx do
      rest = Map.put(pipe("check", "rest"), "kind", "always")

      for more <- [
            [on_label(pipe("check", "rest"), "clean"), on_label(pipe("check", "rest"), "unsure")],
            [rest]
          ] do
        workflow = workflow!(ctx, @new)

        ops =
          as_first_sent(ctx) ++
            [group("rest", "Rest"), wait("later", %{"group" => "rest"}) | more]

        assert {:ok, _landed} = send!(ctx, workflow, ops)
      end
    end

    test "may be an end: the draft keeps it on the step, and a later call is free of it", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, _landed} = send!(ctx, workflow, as_meant(ctx))
      step = fn -> Enum.find(draft(workflow)["steps"], &(&1["id"] == "classify")) end
      assert step.()["ends_on"] == ["clean", "unsure"]

      set = &%{"op" => "set_up_step", "step" => "classify", "ends_on" => &1}
      assert {:error, refused} = send!(ctx, workflow, [set.(["clean"])])
      assert refused =~ "classify also ends with unsure"
      assert {:error, refused} = send!(ctx, workflow, [set.(["tidy"])])
      assert refused =~ "ends_on names some of bad_words, clean"

      wait = %{"op" => "set_up_step", "step" => "notify", "ends_on" => ["ok"]}
      assert {:error, refused} = send!(ctx, workflow, [wait])
      assert refused =~ "no outcomes of its own"
    end

    test "the draft had before refuses no other change", ctx do
      steps = [
        %{
          "id" => "classify",
          "group" => "start",
          "type" => "ai.classify",
          "settings" => %{"prompt" => "{{input}}", "labels" => @labels}
        },
        %{"id" => "rest", "group" => "alert", "type" => "delay", "settings" => %{"seconds" => 5}}
      ]

      workflow =
        workflow!(ctx, %{
          "triggers" => [%{"type" => "manual"}],
          "groups" => [%{"key" => "start"}, %{"key" => "alert"}],
          "steps" => steps,
          "pipes" => [%{"from" => "start", "to" => "alert", "on" => "bad_words"}]
        })

      rename = %{"op" => "rename_step", "step" => "rest", "name" => "Rest a bit"}
      assert {:ok, _landed} = send!(ctx, workflow, [rename])
    end
  end

  describe "what is left to say" do
    test "a step that reads the whole call, once", ctx do
      workflow = workflow!(ctx, @new)
      assert {:ok, %{"left" => [whole]}} = send!(ctx, workflow, as_meant(ctx))

      assert %{
               "part" => %{"step" => "classify"},
               "says" => "\"Look for bad words\" reads all" <> _
             } = whole

      # Said once: a later call that leaves it as it was says nothing of it.
      rename = %{"op" => "rename_step", "step" => "notify", "name" => "Tell me"}
      assert {:ok, landed} = send!(ctx, workflow, [rename])
      refute is_map_key(landed, "left")
    end
  end
end
