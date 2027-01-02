# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.AuditStepPlugin do
  @moduledoc false
  def call(data), do: {:reply, data}
end

defmodule MishkaAutomation.Test.AuditToDoPlugin do
  @moduledoc false

  def call(%{items: items} = data) do
    item = %{
      key: "test_extension.seo",
      label: "Give it a page title",
      done: false,
      rule: "seo_title",
      group: "Search"
    }

    {:reply, %{data | items: items ++ [item]}}
  end
end

defmodule MishkaAutomation.Test.AuditNeverScheduled do
  @moduledoc false

  def call(%{rules: rules} = data) do
    rule = %{tool: "blog:blog_post:*", cap: :never, when: %{"status" => ["scheduled"]}}
    {:reply, %{data | rules: rules ++ [rule]}}
  end
end

defmodule MishkaAutomationWeb.Builder.AuditTest do
  @moduledoc """
  The workflow editor's Audit: every finding at once (E-06), each with its rule, group, detail,
  suggestion and fixes, and each fix's ops clearing its finding as one History row.
  """
  # One test registers a plugin on a global mishka_installer event.
  use MishkaAutomation.Test.Case, async: false

  import MishkaCmsCore.Test.Admin, only: [create_admin: 1]
  import MishkaCmsCore.Test.Text, only: [unmarked: 1]
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias MishkaAutomation.Evals.Packs
  alias MishkaAutomation.Plugins
  alias MishkaAutomation.Resources.Changes.Draft, as: DraftChange
  alias MishkaAutomation.Settings.StandIns
  alias MishkaAutomation.StepType.Page.Fields
  alias MishkaAutomation.Test.{AnswerDesk, BlogDesk}
  alias MishkaAutomation.Tools
  alias MishkaAutomation.Workflow.ToDo
  alias MishkaAutomationWeb.Builder.{Audit, Document}
  alias MishkaAutomationWeb.UIAdapter
  alias MishkaCmsBuilder.Graph
  alias MishkaCmsBuilder.Graph.Op
  alias MishkaCmsCore.Settings

  @draft %{
    "meta" => %{"name" => "Publish a post"},
    "triggers" => [%{"type" => "manual"}],
    "groups" => [
      %{"key" => "collect", "name" => "Collect", "x" => 40, "y" => 40},
      %{"key" => "decide", "name" => "Decide", "x" => 400, "y" => 40}
    ],
    "steps" => [
      %{
        "id" => "fetch",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch the page",
        "settings" => %{"url" => "https://example.com"}
      },
      %{
        "id" => "approve",
        "group" => "decide",
        "type" => "approval",
        "name" => "Approve the post",
        "settings" => %{"prompt" => "Go?", "answered_by" => ["role:publisher"]}
      }
    ],
    "pipes" => [%{"from" => "collect", "to" => "decide"}]
  }

  setup :automation_site

  setup %{site: site, admin: admin, project: project} do
    workflow =
      create_workflow!(
        %{name: "Publish a post", project_id: project.id, draft: @draft},
        actor: admin,
        tenant: site.id
      )

    %{workflow: workflow}
  end

  defp ctx(%{admin: admin}), do: %{actor: admin}

  defp document(draft) do
    {:ok, graph} = draft |> Document.to_graph() |> Graph.builder()
    Graph.dump(graph)
  end

  defp with_steps(steps, groups \\ @draft["groups"], pipes \\ @draft["pipes"]),
    do: %{@draft | "steps" => steps, "groups" => groups, "pipes" => pipes}

  defp problems(found), do: Enum.reject(found, &(&1.level in [:ok, :note]))
  # The findings of `rule`, their words without the bidi isolates a page wraps values in.
  defp ruled(found, rule), do: for(finding <- found, finding.rule == rule, do: words_of(finding))

  defp words_of(%{} = map) when not is_struct(map), do: Map.new(map, &word_of/1)
  defp words_of(other), do: other

  defp word_of({key, text}) when is_binary(text), do: {key, unmarked(text)}
  defp word_of({key, list}) when is_list(list), do: {key, Enum.map(list, &words_of/1)}
  defp word_of(pair), do: pair

  defp applied(document, ops) do
    {:ok, graph} = Graph.builder(document)

    graph =
      Enum.reduce(ops, graph, fn op, graph ->
        {:ok, op} = Op.build(op)

        case Op.apply_to(op, graph) do
          {:ok, graph} -> graph
          {:ok, graph, _id} -> graph
        end
      end)

    Graph.dump(graph)
  end

  defp unset(id, group),
    do: %{"id" => id, "group" => group, "type" => "http", "name" => id, "settings" => %{}}

  defp asking(id, group),
    do: %{
      "id" => id,
      "group" => group,
      "type" => "approval",
      "name" => "Approve",
      "settings" => %{"prompt" => "Go?"}
    }

  test "an empty group and two unset steps are three findings, all at once (E-06)", ctx do
    groups = @draft["groups"] ++ [%{"key" => "later", "name" => "Later", "x" => 800, "y" => 40}]
    draft = with_steps([unset("one", "collect"), unset("two", "decide")], groups)

    found = draft |> document() |> Audit.findings(ctx(ctx)) |> problems()

    assert [%{node: "one", field: "settings"}, %{node: "two", field: "settings"}] =
             ruled(found, "step_setting")

    assert [%{container: "later", fixes: [%{fix: "remove"}]}] = ruled(found, "empty_group")
    assert [_, _, _ | _] = found
  end

  test "a header that carries a secret offers no default, which would only take the headers away",
       ctx do
    call = %{
      "url" => "https://example.com",
      "headers" => %{"Authorization" => "Bearer x"}
    }

    found = fn settings ->
      [
        %{
          "id" => "it",
          "group" => "collect",
          "type" => "http",
          "name" => "It",
          "settings" => settings
        }
      ]
      |> with_steps(@draft["groups"])
      |> document()
      |> Audit.findings(ctx(ctx))
      |> ruled("step_setting")
    end

    assert [%{node: "it", message: message} = secret] = found.(call)
    assert unmarked(message) =~ ~s(The header "Authorization" carries a secret)
    assert secret[:fixes] in [nil, []]

    assert [%{fixes: [%{fix: "default"}]}] =
             found.(%{"url" => "https://example.com", "method" => "SEND"})
  end

  test "an empty group a run skips is a warning; one where pipes split is an error", ctx do
    groups =
      @draft["groups"] ++
        [
          %{"key" => "later", "name" => "Later", "x" => 800, "y" => 40},
          %{"key" => "other", "name" => "Other", "x" => 800, "y" => 400}
        ]

    set = %{"url" => "https://example.com"}

    steps = [
      hd(@draft["steps"]),
      Map.put(unset("file", "later"), "settings", set),
      Map.put(unset("tell", "other"), "settings", set)
    ]

    through = [
      %{"from" => "collect", "to" => "decide"},
      %{"from" => "decide", "to" => "later"},
      %{"from" => "later", "to" => "other"}
    ]

    found = steps |> with_steps(groups, through) |> document() |> Audit.findings(ctx(ctx))

    assert [
             %{
               level: :warning,
               container: "decide",
               message: "Empty group: skipped when it runs",
               fixes: [%{fix: "remove"}]
             }
           ] = ruled(found, "empty_group")

    assert [%{level: :note}] = ruled(found, "ready_groups")

    split = [
      %{"from" => "collect", "to" => "decide"},
      %{"from" => "decide", "to" => "later"},
      %{"from" => "decide", "to" => "other"}
    ]

    found = steps |> with_steps(groups, split) |> document() |> Audit.findings(ctx(ctx))

    assert [%{level: :error, container: "decide", message: "No steps yet"}] =
             ruled(found, "empty_group")

    assert [%{level: :note}] = ruled(found, "ready_groups")
  end

  test "a group holding only an empty inner group is empty: both are skipped, or the outer is an error where pipes split",
       ctx do
    groups =
      @draft["groups"] ++
        [
          %{"key" => "hollow", "name" => "Hollow", "parent" => "decide", "x" => 0, "y" => 0},
          %{"key" => "later", "name" => "Later", "x" => 800, "y" => 40},
          %{"key" => "other", "name" => "Other", "x" => 800, "y" => 400}
        ]

    set = %{"url" => "https://example.com"}

    steps = [
      hd(@draft["steps"]),
      Map.put(unset("file", "later"), "settings", set),
      Map.put(unset("tell", "other"), "settings", set)
    ]

    through = [
      %{"from" => "collect", "to" => "decide"},
      %{"from" => "decide", "to" => "later"},
      %{"from" => "later", "to" => "other"}
    ]

    found = steps |> with_steps(groups, through) |> document() |> Audit.findings(ctx(ctx))

    assert [
             %{container: "decide", level: :warning},
             %{container: "hollow", level: :warning}
           ] = found |> ruled("empty_group") |> Enum.sort_by(& &1.container)

    assert [%{level: :note}] = ruled(found, "ready_groups")

    split = [
      %{"from" => "collect", "to" => "decide"},
      %{"from" => "decide", "to" => "later"},
      %{"from" => "decide", "to" => "other"}
    ]

    found = steps |> with_steps(groups, split) |> document() |> Audit.findings(ctx(ctx))

    assert [%{level: :error}] =
             Enum.filter(ruled(found, "empty_group"), &(&1.container == "decide"))

    assert [%{level: :warning}] =
             Enum.filter(ruled(found, "empty_group"), &(&1.container == "hollow"))
  end

  test "a group holding a step only through an inner group is not empty", ctx do
    groups =
      @draft["groups"] ++
        [%{"key" => "deep", "name" => "Deep", "parent" => "decide", "x" => 0, "y" => 0}]

    steps = [
      hd(@draft["steps"]),
      Map.put(asking("ask", "deep"), "settings", %{
        "prompt" => "Go?",
        "answered_by" => ["role:publisher"]
      })
    ]

    found = steps |> with_steps(groups) |> document() |> Audit.findings(ctx(ctx))

    assert ruled(found, "empty_group") == []
  end

  test "a finding's sentence leaves the part's name to the row that shows it", ctx do
    groups = @draft["groups"] ++ [%{"key" => "later", "name" => "Later", "x" => 800, "y" => 40}]
    fetch = Map.put(unset("one", "collect"), "name", "Fetch it")
    doc = [fetch, asking("ask", "decide")] |> with_steps(groups) |> document()
    names = Map.new(doc.nodes ++ doc.containers, &{&1.id, &1.label})

    pinned = doc |> Audit.findings(ctx(ctx)) |> Enum.filter(&(&1[:node] || &1[:container]))

    assert [_, _, _ | _] = pinned

    for finding <- pinned,
        do: refute(finding.message =~ names[finding[:node] || finding[:container]])
  end

  test "a step's card and the Audit agree on whether it is set up", ctx do
    asking = %{"prompt" => "Why?", "answered_by" => ["role:publisher"]}

    steps =
      for(settings <- [%{"seconds" => nil}, %{}, %{"seconds" => 5}], do: {"delay", settings}) ++
        [
          {"question", Map.put(asking, "form", %{"fields" => []})},
          {"question",
           Map.put(
             asking,
             "form",
             Audit.answer_field() |> List.wrap() |> then(&%{"fields" => &1})
           )}
        ]

    for {type, settings} <- steps do
      wait = %{
        "id" => "wait",
        "group" => "collect",
        "type" => type,
        "name" => "Wait",
        "settings" => settings
      }

      flagged? =
        [wait]
        |> with_steps()
        |> document()
        |> Audit.findings(ctx(ctx))
        |> Enum.any?(&(&1[:node] == "wait" and &1.level == :error))

      assert MishkaAutomationWeb.Builder.Library.set_up?(wait) == not flagged?,
             "#{inspect(settings)}: the card says set up #{not flagged?}"
    end
  end

  test "every finding names its rule, group, detail and suggestion", ctx do
    draft = with_steps([unset("one", "collect"), asking("ask", "decide")])

    for finding <- draft |> document() |> Audit.findings(ctx(ctx)) |> problems() do
      assert finding.rule =~ ~r/^[a-z_]+$/
      assert finding.group in ["Steps", "People", "Groups and pipes"]
      assert String.length(finding.detail) > 10 and String.length(finding.suggestion) > 10
    end

    assert [%{fixes: [%{fix: "me"}]}] =
             draft |> document() |> Audit.findings(ctx(ctx)) |> ruled("answers")
  end

  test "a clean draft passes the four Before you publish rows", ctx do
    found = @draft |> document() |> Audit.findings(ctx(ctx))

    assert [_, _, _, _] = rows = Enum.filter(found, &(&1.group == "Before you publish"))
    assert Enum.all?(rows, &(&1.level == :ok))
    assert problems(found) == []
  end

  test "a step that only reads a page needs nobody's yes, one that sends to it does", ctx do
    call = fn settings ->
      settings = Map.put(settings, "url", "https://example.com")
      step = %{unset("call", "collect") | "settings" => settings}
      at_level(ctx, 4, with_steps([step]))
    end

    for reads <- [%{}, %{"method" => "GET"}, %{"method" => "HEAD"}] do
      found = call.(reads)
      assert ruled(found, "outside_unasked") == []
      assert [%{level: :ok}] = ruled(found, "ready_people")
    end

    found = call.(%{"method" => "POST"})
    assert [%{node: "call", level: :warning}] = ruled(found, "outside_unasked")
    assert [%{level: :note}] = ruled(found, "ready_people")
  end

  test "a failing check says what does not hold yet and how many findings below hold it back",
       ctx do
    found = [unset("one", "collect")] |> with_steps() |> document() |> Audit.findings(ctx(ctx))

    assert [%{level: :note, message: message, detail: detail}] = ruled(found, "ready_steps")
    assert detail =~ "One finding"
    assert message == "Some steps still need something"

    assert [%{level: :ok, message: "Every loop has a cap"}] = ruled(found, "ready_loops")
  end

  test "Remove the group clears an empty group; the group holding the trigger is never empty",
       ctx do
    groups = @draft["groups"] ++ [%{"key" => "later", "name" => "Later", "x" => 800, "y" => 40}]
    doc = @draft["steps"] |> with_steps(groups) |> document()

    assert {:ops, [%{kind: :remove_container, id: "later"}] = ops,
            "Fixed: removed an empty group"} =
             Audit.fix("empty_group", "remove", [{:container, "later"}], doc, ctx(ctx))

    assert ruled(Audit.findings(applied(doc, ops), ctx(ctx)), "empty_group") == []

    lone = document(%{@draft | "steps" => [], "pipes" => []})

    assert [%{container: "decide", fixes: [%{fix: "remove"}]}] =
             ruled(Audit.findings(lone, ctx(ctx)), "empty_group")
  end

  test "Remove the group takes an empty group with the empty groups inside it, the deepest first",
       ctx do
    groups =
      @draft["groups"] ++
        [
          %{"key" => "outer", "name" => "Outer", "x" => 800, "y" => 40},
          %{"key" => "middle", "name" => "Middle", "parent" => "outer"},
          %{"key" => "inner", "name" => "Inner", "parent" => "middle"}
        ]

    doc = @draft["steps"] |> with_steps(groups) |> document()

    assert {:error, refused} = Document.check(%{kind: :remove_container, id: "outer"}, doc, %{})
    assert refused =~ "inner group"

    assert {:ops, ops, "Fixed: removed 3 empty groups"} =
             Audit.fix("empty_group", "remove", [{:container, "outer"}], doc, ctx(ctx))

    assert Enum.map(ops, & &1.id) == ~w(inner middle outer)

    left =
      Enum.reduce(ops, doc, fn op, doc ->
        assert :ok = Document.check(op, doc, %{})
        applied(doc, [op])
      end)

    refute Enum.any?(left.containers, &(&1.id in ~w(outer middle inner)))
  end

  test "a start group holding only the trigger, piped to an approval with no form, is clean",
       ctx do
    approve = %{
      "id" => "approve",
      "group" => "decide",
      "type" => "approval",
      "name" => "Approve the post",
      "settings" => %{
        "prompt" => "Approve the post?",
        "answered_by" => ["role:editor"],
        "timeout_hours" => 1,
        "form" => %{"fields" => []}
      }
    }

    doc = [approve] |> with_steps() |> document()
    found = Audit.findings(doc, ctx(ctx))

    assert problems(found) |> Enum.reject(&(&1.rule == "sandbox")) == []
    assert MishkaAutomationWeb.Builder.Library.set_up?(approve)
  end

  test "a question's prompt and its answerers name the Setup field a row press focuses", ctx do
    question = %{
      "id" => "ask",
      "group" => "decide",
      "type" => "question",
      "name" => "Ask",
      "settings" => %{"form" => %{"fields" => [Audit.answer_field()]}}
    }

    found = [question] |> with_steps() |> document() |> Audit.findings(ctx(ctx))

    assert [%{message: "Prompt is required.", field: "settings"}] =
             found |> ruled("step_setting") |> Enum.filter(&(&1[:node] == "ask"))

    assert [%{node: "ask", message: "Someone answers its cards", field: "answered_by"}] =
             ruled(found, "answers")
  end

  test "each rule reading a path no run holds is a finding on its rules, set up or not", ctx do
    choose = %{
      "id" => "choose",
      "group" => "decide",
      "type" => "condition",
      "name" => "Choose",
      "settings" => %{
        "rules" => [
          %{"path" => "trigger.x", "op" => "eq", "value" => "1"},
          %{"path" => "input.title", "op" => "empty"},
          %{"path" => "steps.ghost.output", "op" => "empty"}
        ]
      }
    }

    empty_prompt = %{asking("approve", "decide") | "settings" => %{"prompt" => ""}}

    for others <- [[], [empty_prompt]] do
      found = [choose | others] |> with_steps() |> document() |> Audit.findings(ctx(ctx))

      assert [first, second] = ruled(found, "rule_path"), "with #{length(others)} unset step"
      assert %{node: "choose", field: "rules", group: "Steps"} = first
      assert first.message =~ "trigger.x"
      assert %{node: "choose", field: "rules"} = second
      assert second.message =~ "ghost"
    end
  end

  test "a step after the lines meet that reads a step its trigger's line never passes is pinned on it",
       ctx do
    choose = %{
      "id" => "choose",
      "group" => "decide",
      "type" => "condition",
      "name" => "Choose",
      "settings" => %{"rules" => [%{"path" => "steps.fetch.output", "op" => "not_empty"}]}
    }

    groups = @draft["groups"] ++ [%{"key" => "back", "name" => "Refunds", "x" => 40, "y" => 400}]
    refund = %{"id" => "refund_call", "group" => "back", "type" => "http", "name" => "Refund"}

    draft =
      [
        Enum.at(@draft["steps"], 0),
        choose,
        Map.put(refund, "settings", %{"url" => "https://example.com"})
      ]
      |> with_steps(
        groups,
        @draft["pipes"] ++ [%{"from" => "back", "to" => "decide", "kind" => "meet"}]
      )
      |> Map.put("triggers", [
        %{"type" => "manual"},
        %{"type" => "webhook", "key" => "refund", "group" => "back"}
      ])

    found = draft |> document() |> Audit.findings(ctx(ctx))

    assert [%{node: "choose", group: "Steps", level: :error, message: message}] =
             ruled(found, "line_read")

    assert unmarked(message) ==
             "Choose reads Fetch the page, but runs from Refunds never pass Fetch the page."
  end

  test "a start no installed trigger type runs is a warning on it, and the draft still publishes",
       ctx do
    draft =
      Map.put(@draft, "triggers", [%{"type" => "chat", "settings" => %{"channel" => "support"}}])

    doc = document(draft)
    found = Audit.findings(doc, ctx(ctx))

    assert [%{node: node, level: :warning, group: "Before you publish", message: message}] =
             ruled(found, "trigger_type")

    nodes = Enum.map(doc.nodes, &MishkaAutomationWeb.Builder.Helpers.field(&1, :id))
    assert node in (nodes -- ["fetch", "approve"])
    assert message == "No installed trigger type runs this start: it will not fire."
    assert @draft |> document() |> Audit.findings(ctx(ctx)) |> ruled("trigger_type") == []

    assert [%{"warning" => true, "trigger" => 1, "rule" => "trigger_type"}] =
             MishkaAutomation.Resources.Changes.Draft.problems(draft)
  end

  test "a condition of a start on a value its field never has, and a role no project has, are told",
       ctx do
    found = fn only_when, role ->
      settings = %{"event" => "cms_core:media:any_create", "only_when" => only_when}

      tell = %{
        "id" => "tell",
        "group" => "collect",
        "type" => "cms.notify",
        "name" => "Tell them",
        "settings" => %{"to" => ["role:" <> role], "title" => "New"}
      }

      [tell]
      |> with_steps()
      |> Map.put("triggers", [%{"type" => "event", "settings" => settings}])
      |> document()
      |> Audit.findings(ctx(ctx))
    end

    wrong = found.(~s(type is "image"), "editors")
    assert [%{level: :warning, message: never}] = ruled(wrong, "trigger_value")
    assert unmarked(never) =~ "It is one of: images, videos, audio, documents."
    assert [%{node: "tell", group: "People", message: nobody}] = ruled(wrong, "no_role")
    assert unmarked(nobody) =~ "The roles are: viewer, runner, editor, publisher."

    second = found.(~s(name is "Logo" and type is "video"), "editor")
    assert [%{message: never}] = ruled(second, "trigger_value")
    assert unmarked(never) =~ ~s(compares type with "video")

    right = found.(~s(type is not "videos"), "editor")
    assert ruled(right, "trigger_value") ++ ruled(right, "no_role") == []
    assert ruled(found.(~s(name is "image"), "editor"), "trigger_value") == []
    assert ruled(found.(~s(type contains "image"), "editor"), "trigger_value") == []
  end

  test "a schedule that hands no value for an input every run needs is told", ctx do
    found = fn field, type, settings ->
      @draft
      |> Map.put("triggers", [%{"type" => type, "settings" => settings}])
      |> Map.put("inputs", %{
        "fields" => [Map.merge(%{"name" => "message", "label" => "Message"}, field)]
      })
      |> document()
      |> Audit.findings(ctx(ctx))
      |> ruled("start_input")
    end

    nightly = %{"cron" => "0 2 * * *"}
    needed = %{"type" => "string", "required" => true}

    assert [%{level: :warning, group: "Before you publish", message: message}] =
             found.(needed, "schedule", nightly)

    assert message =~ ~s("Message") and message =~ "starts nothing"

    assert [_told] = found.(needed, "event", %{"event" => "cms_core:media:any_create"})

    assert found.(Map.put(needed, "default", "Hello"), "schedule", nightly) == []
    assert found.(%{needed | "required" => false}, "schedule", nightly) == []
    assert found.(needed, "manual", %{}) == []
    assert found.(needed, "event", %{"event" => "shop:nobody:knows"}) == []
    assert found.(Map.put(needed, "name", "scheduled_for"), "schedule", nightly) == []
  end

  test "a condition of a start on a field its event never hands is told, with the ones it has",
       ctx do
    found = fn event, only_when ->
      settings = %{"event" => event, "only_when" => only_when}

      @draft
      |> Map.put("triggers", [%{"type" => "event", "settings" => settings}])
      |> document()
      |> Audit.findings(ctx(ctx))
    end

    event = "cms_core:media:any_create"

    assert [%{level: :warning, group: "Before you publish", message: message}] =
             ruled(found.(event, ~s(type is "images" and headline is "Logo")), "trigger_field")

    assert message =~ "Only when reads headline, which"
    assert message =~ "It hands: " and message =~ "name"

    assert ruled(found.(event, ~s(name is "Logo")), "trigger_field") == []

    # Beside an error of the draft too, not only once it is mended.
    settings = %{"event" => event, "only_when" => ~s(headline is "Logo")}
    [first | rest] = @draft["steps"]

    both =
      %{@draft | "steps" => [Map.put(first, "type", "no_such_step") | rest]}
      |> Map.put("triggers", [%{"type" => "event", "settings" => settings}])
      |> document()
      |> Audit.findings(ctx(ctx))

    assert [%{level: :warning, detail: detail}] = ruled(both, "trigger_field")
    assert unmarked(detail) =~ ~s(with "is", no event ever starts a run; with "is not", every one)
    assert Enum.any?(both, &(&1.level == :error))
    assert ruled(found.(event, nil), "trigger_field") == []
    assert ruled(found.("shop:nobody:knows", ~s(headline is "Logo")), "trigger_field") == []
  end

  test "a For each or a Fan out with no Join in its group is an error, before a run fails on it",
       ctx do
    steps = fn join ->
      each = %{
        "id" => "each",
        "group" => "collect",
        "type" => "for_each",
        "name" => "Each page",
        "settings" => %{"times" => 2}
      }

      log = %{
        "id" => "log",
        "group" => "collect",
        "type" => "flow.log",
        "name" => "Say it",
        "settings" => %{"message" => "One page"}
      }

      [each, log | join]
    end

    draft = with_steps(steps.([]), [hd(@draft["groups"])], [])
    found = draft |> document() |> Audit.findings(ctx(ctx))

    assert [%{level: :error, group: "Steps", node: "each", message: message}] =
             ruled(found, "no_join")

    assert message =~ "Each page has no Join step in its group"

    assert Enum.any?(
             MishkaAutomation.Resources.Changes.Draft.problems(draft),
             &(&1["step"] == "each" and unmarked(&1["message"]) =~ "no Join step" and
                 is_nil(&1["warning"]))
           )

    # Beside a start without its event, a group nothing leads to, or a draft that does not compile, it
    # is said all the same.
    start = [%{"type" => "event", "settings" => %{}}]
    lost = %{"key" => "lost", "name" => "Lost", "mode" => "in_order"}
    astray = &Map.put(&1, "fallback", "no_such_rule")

    for worse <- [
          Map.put(draft, "triggers", start),
          Map.update!(draft, "groups", &(&1 ++ [lost])),
          draft
          |> Map.put("triggers", start)
          |> Map.update!("steps", fn all -> Enum.map(all, astray) end)
        ] do
      found = worse |> document() |> Audit.findings(ctx(ctx))
      assert [%{node: "each"}] = ruled(found, "no_join")

      assert Enum.count(found, &(&1.level == :error)) > 1
    end

    join = [%{"id" => "back", "group" => "collect", "type" => "join", "name" => "Together"}]
    joined = with_steps(steps.(join), [hd(@draft["groups"])], [])
    assert joined |> document() |> Audit.findings(ctx(ctx)) |> ruled("no_join") == []
  end

  describe "an outcome no path follows" do
    defp typed(id, type, settings),
      do: %{
        "id" => id,
        "group" => "collect",
        "type" => type,
        "name" => String.capitalize(id),
        "settings" => settings
      }

    defp no_path(ctx, steps, groups, pipes) do
      steps
      |> with_steps(groups, pipes)
      |> document()
      |> Audit.findings(ctx(ctx))
      |> ruled("no_path")
    end

    test "is a warning on its step when steps after it would not run, whatever its type", ctx do
      [collect, _decide] = @draft["groups"]
      say = typed("say", "flow.log", %{"message" => "Done"})
      labels = [%{"key" => "billing", "means" => "Money"}, %{"key" => "bug", "means" => "Broken"}]

      lost = [
        {"ai.agent", %{"prompt" => "Look"},
         "it is refused, it stops at its cap, a person stops it or it may use none of its tools"},
        {"ai.classify", %{"prompt" => "Sort", "labels" => labels}, "it is refused"},
        {"flow.subflow", %{"workflow_id" => ctx.workflow.id}, "it fails"},
        {"knowledge.search", %{"query" => "Refunds"}, "it finds nothing"}
      ]

      for {type, settings, endings} <- lost do
        assert [%{node: "work", level: :warning, group: "Steps", message: message}] =
                 no_path(ctx, [typed("work", type, settings), say], [collect], [])

        assert message =~ "Work has no path for when #{endings}: a run that ends there"
      end
    end

    test "may be an end: the fix writes it on the step, and the finding is gone", ctx do
      search = typed("work", "knowledge.search", %{"query" => "Refunds"})
      say = typed("say", "flow.log", %{"message" => "Done"})
      doc = [search, say] |> with_steps([hd(@draft["groups"])], []) |> document()

      assert [%{fixes: [%{fix: "ends", label: "It may end there"}]}] =
               ruled(Audit.findings(doc, ctx(ctx)), "no_path")

      assert {:ops, [%{kind: :set_data, id: "work", path: ["ends_on"], value: [_one]}] = ops, _} =
               Audit.fix("no_path", "ends", [{:node, "work"}], doc, ctx(ctx))

      ended = applied(doc, ops)
      assert ruled(Audit.findings(ended, ctx(ctx)), "no_path") == []
      assert %{"ends_on" => [_named]} = hd(Document.to_draft(ended)["steps"])
    end

    test "is none on a last step, one that chooses a path, or one that asks", ctx do
      agent = typed("agent", "ai.agent", %{"prompt" => "Look"})
      rules = %{"rules" => [%{"path" => "input.topic", "op" => "eq", "value" => "x"}]}
      say = %{typed("say", "flow.log", %{"message" => "Done"}) | "group" => "decide"}
      groups = @draft["groups"]

      assert no_path(ctx, [agent], [hd(groups)], []) == []

      assert no_path(ctx, [typed("choose", "condition", rules), say], groups, @draft["pipes"]) ==
               []

      assert no_path(ctx, [asking("ask", "collect"), say], groups, @draft["pipes"]) == []
    end

    test "names what a failure path does not catch, as the run ends there with a warning", ctx do
      task = %{"task" => "Look"}
      say = %{typed("say", "flow.log", %{"message" => "Done"}) | "group" => "decide"}
      pipe = %{"from" => "collect", "to" => "decide", "kind" => "failure"}
      caught = &no_path(ctx, [typed("work", "agent.session", task), say], @draft["groups"], [&1])

      assert [%{node: "work", level: :warning, message: message}] =
               caught.(Map.put(pipe, "on", "late"))

      assert unmarked(message) =~ "Work has no path for when it fails or a person stops it"

      assert [%{message: message}] = caught.(Map.put(pipe, "on", "stopped"))
      assert unmarked(message) =~ "Work has no path for when it is late or it fails"
    end

    test "is none on the last step of a branch, and one on a step before it", ctx do
      group = &Map.merge(hd(@draft["groups"]), %{"mode" => &1, "rules" => &2})
      agent = typed("agent", "ai.agent", %{"prompt" => "Look"})
      say = typed("say", "flow.log", %{"message" => "Done"})
      each = group.("for_each", %{"items" => "input.items"})

      assert no_path(ctx, [agent, say], [group.("together", %{})], []) == []
      assert no_path(ctx, [agent], [each], []) == []
      assert [%{node: "agent"}] = no_path(ctx, [agent, say], [each], [])
    end

    test "names a label of a Classify only when no pipe takes it, as one that names no label does",
         ctx do
      labels = [%{"key" => "order", "means" => "Buys"}, %{"key" => "bad", "means" => "Complains"}]
      sort = typed("sort", "ai.classify", %{"prompt" => "Sort", "labels" => labels})
      say = %{typed("say", "flow.log", %{"message" => "Bad"}) | "group" => "decide"}
      pipe = %{"from" => "collect", "to" => "decide"}

      is_bad = %{"value" => "steps.sort.output.label", "is" => "eq", "compared_with" => "bad"}
      drawn = &no_path(ctx, [sort, say], @draft["groups"], [Map.merge(pipe, &1)])

      for open <- [
            %{"kind" => "always"},
            %{"kind" => "condition", "condition" => is_bad}
          ] do
        assert [%{node: "sort", level: :warning, message: message}] = drawn.(open)
        assert message =~ "Sort has no path for when it is refused: a run that ends there"
      end

      assert [%{message: message}] = drawn.(%{"kind" => "success", "on" => "bad"})
      assert message =~ ~s(for when it ends with "order", it is not sure or it is refused)
    end

    test "is said of a person's draft and stops no publish", ctx do
      steps = [
        typed("agent", "ai.agent", %{"prompt" => "Look"}),
        typed("say", "flow.log", %{"message" => "Done"})
      ]

      draft = with_steps(steps, [hd(@draft["groups"])], [])

      assert [%{level: :warning}] =
               draft |> document() |> Audit.findings(ctx(ctx)) |> ruled("no_path")

      assert {:ok, _definition} = MishkaAutomation.Workflow.Draft.definition(draft)
    end
  end

  describe "a read of a step inside a for-each group" do
    defp each_draft(mode, pipe) do
      choose = %{
        "id" => "choose",
        "group" => "decide",
        "type" => "condition",
        "name" => "Choose",
        "settings" => %{"rules" => [%{"path" => "steps.fetch.output", "op" => "not_empty"}]}
      }

      [collect, decide] = @draft["groups"]
      collect = Map.merge(collect, %{"mode" => each_mode(mode), "rules" => rules(mode)})
      with_steps([Enum.at(@draft["steps"], 0), choose], [collect, decide], [pipe])
    end

    defp rules("for_each"), do: %{"items" => "input.pages"}
    defp rules("counted"), do: %{"times" => 4}
    defp rules(_mode), do: %{}

    defp each_mode("counted"), do: "for_each"
    defp each_mode(mode), do: mode

    @plain %{"from" => "collect", "to" => "decide"}

    test "from a later step of a group that runs a count names its join too", ctx do
      found = "counted" |> each_draft(@plain) |> document() |> Audit.findings(ctx(ctx))

      assert [%{node: "choose", level: :warning, message: message}] = ruled(found, "inner_read")
      assert unmarked(message) =~ "steps.collect__join.output"
    end

    test "a count above the group's items limit is an error of the draft", ctx do
      [collect, decide] = @draft["groups"]

      collect =
        Map.merge(collect, %{"mode" => "for_each", "rules" => %{"times" => 5, "max_items" => 3}})

      draft = with_steps([Enum.at(@draft["steps"], 0)], [collect, decide], [@plain])
      found = draft |> document() |> Audit.findings(ctx(ctx))

      assert Enum.any?(
               found,
               &(&1.level == :error and
                   unmarked(&1.message) =~ "runs 5 times; its items limit allows at most 3")
             )
    end

    test "from a later step is a warning on it, naming the group's join to read instead", ctx do
      found = "for_each" |> each_draft(@plain) |> document() |> Audit.findings(ctx(ctx))

      assert [%{node: "choose", group: "Steps", level: :warning, message: message}] =
               ruled(found, "inner_read")

      assert unmarked(message) =~ "Choose reads Fetch the page"
      assert unmarked(message) =~ "steps.collect__join.output"
    end

    test "from a pipe's condition is a warning on the pipe", ctx do
      pipe =
        Map.put(@plain, "condition", %{
          "value" => "steps.fetch.output.status",
          "is" => "eq",
          "compared_with" => "200"
        })

      doc = "for_each" |> each_draft(pipe) |> document()
      found = Audit.findings(doc, ctx(ctx))
      [edge] = doc.edges

      assert [%{edge: edge_id, level: :warning}, %{node: "choose"}] =
               found |> ruled("inner_read") |> Enum.sort_by(&Map.has_key?(&1, :node))

      assert edge_id == MishkaAutomationWeb.Builder.Helpers.field(edge, :id)
    end

    defp reading(paths, first \\ nil) do
      note = %{
        "id" => "note",
        "group" => "decide",
        "type" => "flow.log",
        "name" => "Note",
        "settings" => %{
          "level" => "info",
          "message" =>
            Enum.map_join(["Read" | paths], " ", &if(&1 == "Read", do: &1, else: "{{#{&1}}}"))
        }
      }

      extract = %{
        "id" => "read",
        "group" => "collect",
        "type" => "ai.extract",
        "name" => "Read it",
        "settings" => %{
          "prompt" => "Read {{input.text}}",
          "fields" => [%{"name" => "price", "kind" => "number", "needed" => true, "help" => ""}]
        }
      }

      with_steps([first || extract, note], @draft["groups"], [@plain])
    end

    defp no_value(ctx, draft),
      do: draft |> document() |> Audit.findings(ctx(ctx)) |> ruled("no_value")

    test "of a path no step gives is a warning on the step that reads it", ctx do
      assert [] =
               no_value(
                 ctx,
                 reading(~w(steps.read.output.price steps.read.output.model steps.read.output
                            steps.read.outcome steps.read.output.error steps.read.output.why))
               )

      for {path, said} <- [
            {"steps.read.output.prize", "Read it gives no prize"},
            {"steps.read.price", "under steps.read.output"},
            {"steps.raed.output.price", "no step has that id"}
          ] do
        assert [%{node: "note", group: "Steps", level: :warning, message: message}] =
                 no_value(ctx, reading([path]))

        assert unmarked(message) =~ "Note reads #{path}"
        assert unmarked(message) =~ said
      end
    end

    test "of a name inside a text, a number or a yes or no is a warning: they hold none", ctx do
      session = %{
        "id" => "session",
        "group" => "collect",
        "type" => "agent.session",
        "name" => "Triage it",
        "settings" => %{
          "task" => "Read {{input.text}}",
          "fields" => [%{"name" => "subject", "kind" => "text", "needed" => true, "help" => ""}]
        }
      }

      assert [] =
               no_value(
                 ctx,
                 reading(
                   ~w(steps.session.output.answer steps.session.output.output.subject),
                   session
                 )
               )

      assert [%{node: "note", message: message}] =
               no_value(ctx, reading(["steps.session.output.answer.subject"], session))

      assert unmarked(message) =~ "Note reads steps.session.output.answer.subject"
      assert unmarked(message) =~ "Triage it gives no answer.subject"

      assert [%{message: message}] = no_value(ctx, reading(["steps.read.output.price.amount"]))
      assert unmarked(message) =~ "Read it gives no price.amount"
    end

    test "of a path in a pipe's condition is a warning on the pipe", ctx do
      pipe =
        Map.put(@plain, "condition", %{
          "value" => "steps.read.output.prize",
          "is" => "not_empty"
        })

      draft = Map.put(reading([]), "pipes", [pipe])
      [edge] = document(draft).edges
      id = MishkaAutomationWeb.Builder.Helpers.field(edge, :id)

      assert [%{edge: ^id, level: :warning}] = no_value(ctx, draft)
    end

    test "of a step whose values are not known in advance is no warning", ctx do
      tool = %{
        "id" => "read",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Use a tool",
        "settings" => %{"tool" => "blog.posts.read"}
      }

      assert [] = no_value(ctx, reading(["steps.read.output.anything"], tool))

      http = %{
        "id" => "read",
        "group" => "collect",
        "type" => "http",
        "name" => "Fetch",
        "settings" => %{"url" => "https://example.com"}
      }

      assert [] = no_value(ctx, reading(["steps.read.output.body.items.0.name"], http))
    end

    test "of a field no record of a list has is a warning, in a loop over it too", ctx do
      read = %{
        "id" => "read",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Read the files",
        "settings" => %{"tool" => "runtime:media:read"}
      }

      loop = %{
        "key" => "decide",
        "name" => "Each file",
        "mode" => "for_each",
        "rules" => %{"items" => "steps.read.output.records"}
      }

      groups = Enum.map(@draft["groups"], &if(&1["key"] == "decide", do: loop, else: &1))
      of = fn paths -> no_value(ctx, Map.put(reading(paths, read), "groups", groups)) end

      assert [] = of.(~w(item item.name steps.read.output.records steps.read.output.count))
      assert [%{node: "note", message: message}] = of.(["item.title"])
      assert message =~ "Note reads item.title, but what Read the files lists has no such field"
      assert message =~ "It has " and message =~ "name"
      assert [%{node: "note"}] = of.(["steps.read.output.records.0.title"])
    end

    test "of a step that runs later is a warning, a loop's list named by its group", ctx do
      later = fn draft ->
        draft |> document() |> Audit.findings(ctx(ctx)) |> ruled("later_read")
      end

      log = fn id, text ->
        %{
          "id" => id,
          "group" => "collect",
          "type" => "flow.log",
          "name" => id,
          "settings" => %{"message" => text}
        }
      end

      loop = %{
        "key" => "each",
        "name" => "Each item",
        "mode" => "for_each",
        "parent" => "collect",
        "rules" => %{"items" => "input.items"}
      }

      inner = %{log.("inside", "{{item}}") | "group" => "each"}

      down = %{
        log.("down", "")
        | "type" => "data.transform",
          "settings" => %{
            "set" => %{
              "list" => %{
                "filter" => "steps.each__join.output",
                "where" => %{"status" => "failed"}
              }
            }
          }
      }

      groups = @draft["groups"]
      last = with_steps([down, inner], groups ++ [loop], [])
      assert [%{node: "down", level: :warning, message: message}] = later.(last)
      assert message =~ "down reads Each item, which has not run by then"

      first = with_steps([down, inner], groups ++ [Map.put(loop, "place", 0)], [])
      assert [] = later.(first)

      in_order = [log.("one", "Hi"), log.("two", "{{steps.one.output}}")]
      assert [] = later.(with_steps(in_order, groups, []))
      assert [%{node: "two"}] = later.(with_steps(Enum.reverse(in_order), groups, []))

      together =
        Enum.map(
          groups,
          &if(&1["key"] == "collect", do: Map.put(&1, "mode", "together"), else: &1)
        )

      assert [%{node: "two"}] = later.(with_steps(in_order, together, []))
    end

    test "of an answer that asks for changes is right in the step it is sent back to", ctx do
      step = fn id, type, settings ->
        %{"id" => id, "group" => "collect", "type" => type, "name" => id, "settings" => settings}
      end

      write = &step.("write", "flow.log", %{"message" => &1})

      look = step.("look", "approval", %{"prompt" => "Go?", "answered_by" => ["role:publisher"]})

      last = step.("last", "flow.log", %{"message" => "Done"})

      later = fn steps ->
        steps
        |> with_steps(@draft["groups"], [])
        |> document()
        |> Audit.findings(ctx(ctx))
        |> ruled("later_read")
        |> Enum.map(& &1.node)
      end

      assert later.([write.("{{steps.look.output.note}} {{steps.write.output}}"), look]) ==
               []

      assert later.([write.("{{steps.write.output}}"), last]) == ["write"]
      assert later.([write.("{{steps.last.output}}"), last, look]) == ["write"]
      assert later.([write.("{{steps.last.output}}"), look, last]) == ["write"]
    end

    test "a together group's step is read from outside with no warning", ctx do
      found = "together" |> each_draft(@plain) |> document() |> Audit.findings(ctx(ctx))
      assert ruled(found, "inner_read") == []
    end

    test "a for-each inside a together group is judged on its own: its sibling is warned",
         ctx do
      [collect, decide] = @draft["groups"]

      groups = [
        Map.put(collect, "mode", "together"),
        %{
          "key" => "pages",
          "name" => "Pages",
          "mode" => "for_each",
          "parent" => "collect",
          "place" => 0,
          "rules" => %{"items" => "input.pages"}
        },
        decide
      ]

      sibling = %{
        "id" => "sibling",
        "group" => "collect",
        "type" => "condition",
        "name" => "Sibling",
        "settings" => %{"rules" => [%{"path" => "steps.fetch.output", "op" => "not_empty"}]}
      }

      fetch = %{Enum.at(@draft["steps"], 0) | "group" => "pages"}
      found = [fetch, sibling] |> with_steps(groups) |> document() |> Audit.findings(ctx(ctx))

      assert [%{node: "sibling", level: :warning, message: message}] = ruled(found, "inner_read")
      assert unmarked(message) =~ "steps.pages__join.output"
    end
  end

  test "Fix all 2 names the person pressing it on both steps, as one History row", ctx do
    doc = [asking("a", "collect"), asking("b", "decide")] |> with_steps() |> document()

    assert [
             %{node: "a", group: "People", message: "Someone answers its cards"},
             %{node: "b"}
           ] =
             ruled(Audit.findings(doc, ctx(ctx)), "answers")

    refute Enum.any?(Audit.findings(doc, ctx(ctx)), &(&1.message =~ "Answered by"))

    assert {:ops, ops, "Fixed: you answer the cards of 2 steps"} =
             Audit.fix("answers", "me", [{:node, "a"}, {:node, "b"}], doc, ctx(ctx))

    me = "user:" <> ctx.admin.id
    assert Enum.all?(ops, &(&1.value == [me]))
    assert ruled(Audit.findings(applied(doc, ops), ctx(ctx)), "answers") == []
  end

  test "the document's fix/5 is the Audit's", ctx do
    doc = [asking("a", "collect")] |> with_steps() |> document()

    assert Document.fix("answers", "me", [{:node, "a"}], doc, ctx(ctx)) ==
             Audit.fix("answers", "me", [{:node, "a"}], doc, ctx(ctx))
  end

  test "a fix whose finding is gone says so", ctx do
    doc = document(@draft)

    assert {:error, "This is fixed already."} =
             Audit.fix("answers", "me", [{:node, "approve"}], doc, ctx(ctx))
  end

  test "a half-written condition is made always", ctx do
    pipes = [
      %{
        "from" => "collect",
        "to" => "decide",
        "condition" => %{"value" => "steps.fetch.output.ok", "is" => "eq"}
      }
    ]

    doc = @draft["steps"] |> with_steps(@draft["groups"], pipes) |> document()

    assert [%{edge: edge, fixes: [%{fix: "always"}]}] =
             ruled(Audit.findings(doc, ctx(ctx)), "pipe_rule")

    assert {:ops, ops, _label} = Audit.fix("pipe_rule", "always", [{:edge, edge}], doc, ctx(ctx))
    assert ruled(Audit.findings(applied(doc, ops), ctx(ctx)), "pipe_rule") == []
  end

  test "an unknown pipe kind is its own finding" do
    pipes = [%{"from" => "collect", "to" => "decide", "kind" => "otherwise"}]
    draft = @draft["steps"] |> with_steps(@draft["groups"], pipes)

    assert {:error, [%{rule: "pipe_kind", pipe: 1}]} =
             MishkaAutomation.Workflow.Draft.compile(draft)
  end

  test "a loop with no cap is capped at 3 runs, the first counted", ctx do
    pipes = @draft["pipes"] ++ [%{"from" => "decide", "to" => "decide"}]
    doc = @draft["steps"] |> with_steps(@draft["groups"], pipes) |> document()

    assert [%{edge: edge, fixes: [%{fix: "cap", label: "Cap it at 3"}]}] =
             ruled(Audit.findings(doc, ctx(ctx)), "loop_cap")

    assert {:ops, ops, said} = Audit.fix("loop_cap", "cap", [{:edge, edge}], doc, ctx(ctx))
    assert unmarked(said) == "Fixed: capped a loop at 3"

    fixed = applied(doc, ops)
    assert ruled(Audit.findings(fixed, ctx(ctx)), "loop_cap") == []

    assert %{label: "At most 3 runs", max_visits: 3, data: %{"kind" => "loop"}} =
             Enum.find(fixed.edges, &(&1.id == edge))
  end

  test "a question with no field gets an answer field", ctx do
    ask = %{
      "id" => "ask",
      "group" => "decide",
      "type" => "question",
      "name" => "Ask",
      "settings" => %{"prompt" => "Why?", "answered_by" => ["role:editor"]}
    }

    doc = [hd(@draft["steps"]), ask] |> with_steps() |> document()

    assert [%{node: "ask", field: "form_fields", fixes: [%{fix: "add_field"}]}] =
             ruled(Audit.findings(doc, ctx(ctx)), "question_form")

    assert {:ops, ops, _label} =
             Audit.fix("question_form", "add_field", [{:node, "ask"}], doc, ctx(ctx))

    assert [%{value: %{"fields" => [%{"name" => "answer"}]}}] = ops
  end

  test "a group nothing leads into is connected from the group before it", ctx do
    doc = @draft["steps"] |> with_steps(@draft["groups"], []) |> document()

    assert [%{container: "decide", fixes: [%{fix: "connect"}]} = found] =
             ruled(Audit.findings(doc, ctx(ctx)), "unreached")

    refute Map.has_key?(found, :node)
    assert unmarked(found.message) =~ "Nothing leads to the group Decide."

    assert {:ops, [%{kind: :add_edge, item: %{"from" => "collect", "to" => "decide"}}] = ops, _} =
             Audit.fix("unreached", "connect", [{:container, "decide"}], doc, ctx(ctx))

    assert ruled(Audit.findings(applied(doc, ops), ctx(ctx)), "unreached") == []
  end

  test "a group inside a group nothing leads into is connected through the group on the canvas holding it",
       ctx do
    groups =
      @draft["groups"] ++
        [%{"key" => "inner", "name" => "Inner", "parent" => "decide"}]

    approve = %{Enum.at(@draft["steps"], 1) | "group" => "inner"}
    doc = [hd(@draft["steps"]), approve] |> with_steps(groups, []) |> document()

    assert [%{container: "inner", fixes: [%{fix: "connect"}]} = found] =
             ruled(Audit.findings(doc, ctx(ctx)), "unreached")

    assert unmarked(found.message) =~ "It runs inside Decide, so draw a pipe into Decide"
    assert unmarked(found.suggestion) =~ "Draw a pipe into Decide"

    assert {:ops, [%{kind: :add_edge, item: %{"from" => "collect", "to" => "decide"}}] = ops, _} =
             Audit.fix("unreached", "connect", [{:container, "inner"}], doc, ctx(ctx))

    assert ruled(Audit.findings(applied(doc, ops), ctx(ctx)), "unreached") == []
  end

  test "a together group nothing leads into is named by the group, never by a step the draft made",
       ctx do
    groups = [
      hd(@draft["groups"]),
      %{
        "key" => "c_t8xf2hai",
        "name" => "Outer stage",
        "mode" => "together",
        "x" => 400,
        "y" => 40
      }
    ]

    approve = %{Enum.at(@draft["steps"], 1) | "group" => "c_t8xf2hai"}
    doc = [hd(@draft["steps"]), approve] |> with_steps(groups, []) |> document()

    assert [%{container: "c_t8xf2hai", message: message, fixes: [%{fix: "connect"}]} = found] =
             ruled(Audit.findings(doc, ctx(ctx)), "unreached")

    refute Map.has_key?(found, :node)
    assert unmarked(message) =~ "Nothing leads to the group Outer stage."
    refute unmarked(message) =~ "__"

    assert [%{message: saved}] =
             doc
             |> Document.to_draft()
             |> MishkaAutomation.Resources.Changes.Draft.problems()
             |> Audit.pinned(doc)

    assert saved == message
  end

  describe "a step that reaches outside" do
    @mail %{
      "id" => "mail",
      "group" => "collect",
      "type" => "cms.send_email",
      "name" => "Mail",
      "settings" => %{"to" => "ana@example.org", "subject" => "Hello", "body" => "Hi"}
    }

    defp at_level(ctx, level, draft) do
      ctx.workflow |> Ash.Seed.update!(%{level: level})

      draft
      |> document()
      |> Audit.findings(Map.merge(ctx(ctx), %{id: ctx.workflow.id, site_id: ctx.site.id}))
    end

    test "runs with nobody asked only at the level that lets it", ctx do
      draft = with_steps([@mail])

      for level <- 1..3 do
        found = at_level(ctx, level, draft)
        assert {level, []} == {level, ruled(found, "outside_unasked")}

        assert [%{level: :ok, message: "No outside action without a person"}] =
                 ruled(found, "ready_people")
      end

      found = at_level(ctx, 4, draft)
      assert [%{node: "mail", level: :warning}] = ruled(found, "outside_unasked")
      assert [%{level: level}] = ruled(found, "ready_people")
      refute level == :ok
    end

    test "waits for a person in each run, which is said when nobody starts it by hand", ctx do
      schedule = [%{"type" => "schedule", "settings" => %{"cron" => "0 9 * * 1"}}]
      weekly = %{with_steps([@mail]) | "triggers" => schedule}

      assert [] == ctx |> at_level(4, weekly) |> ruled("waits_each_time")
      assert [] == ctx |> at_level(1, with_steps([@mail])) |> ruled("waits_each_time")

      assert [%{level: :note, message: message} = said] =
               ctx |> at_level(1, weekly) |> ruled("waits_each_time")

      assert message == ~s(Each run waits for a person at "#{@mail["name"]}")
      assert said.suggestion =~ "Trust tab"

      # An approval before a step lets it go; what stands before the approval still waits.
      asks = Enum.at(@draft["steps"], 1)
      asked = &%{with_steps(&1) | "triggers" => schedule}
      mail = Map.put(@mail, "group", "decide")
      assert [] == ctx |> at_level(1, asked.([asks, mail])) |> ruled("waits_each_time")
      assert [_said] = ctx |> at_level(1, asked.([mail, asks])) |> ruled("waits_each_time")

      assert [] ==
               ctx
               |> at_level(1, asked.([Map.put(asks, "group", "collect"), mail]))
               |> ruled("waits_each_time")
    end

    test "is asked about at level 4 by its group's level, its own look or an approval", ctx do
      [collect, decide] = @draft["groups"]
      held = with_steps([@mail], [Map.put(collect, "level", 2), decide])
      looked = with_steps([Map.put(@mail, "review", "before")])
      approved = with_steps([@mail | Enum.drop(@draft["steps"], 1)])

      for draft <- [held, looked, approved] do
        assert [] == ctx |> at_level(4, draft) |> ruled("outside_unasked")
      end
    end

    test "says when the site sends no email", ctx do
      assert [] == ctx |> at_level(1, with_steps([@mail])) |> ruled("no_mail")

      {:ok, _none} = Settings.put("mailer.provider", "none", site_id: ctx.site.id)

      assert [%{node: "mail", level: :warning, message: "This site sends no email yet"}] =
               ctx |> at_level(1, with_steps([@mail])) |> ruled("no_mail")

      assert [] == ctx |> at_level(1, @draft) |> ruled("no_mail")
    end

    test "says when nobody an email step names could get it", ctx do
      mate =
        Ash.Seed.update!(create_user!(site_id: ctx.site.id), %{confirmed_at: DateTime.utc_now()})

      stranger = create_user!(site_id: create_site!().id)

      named = fn to ->
        mail = put_in(@mail, ["settings", "to"], to)
        ctx |> at_level(1, with_steps([mail])) |> ruled("mail_nobody")
      end

      assert [%{node: "mail", level: :warning, message: "Nobody would get this email"}] =
               named.("user:" <> stranger.id)

      assert [_none_holds_it] = named.("role:publisher, user:" <> stranger.id)

      for to <- ["user:#{mate.id}, user:#{stranger.id}", "starter", "ana@example.org"],
          do: assert([] == named.(to))
    end
  end

  test "a workflow never tried in the sandbox has a warning whose fix opens the Preview, so it never reads ready",
       ctx do
    ctx = Map.put(ctx(ctx), :id, ctx.workflow.id)
    found = @draft |> document() |> Audit.findings(ctx)

    assert [%{level: :warning, fixes: [%{fix: "try"}]}] = ruled(found, "sandbox")

    assert {:window, MishkaAutomationWeb.Builder.Preview.Window} =
             Audit.fix("sandbox", "try", [], document(@draft), ctx)
  end

  test "a live workflow with nothing to publish is not asked for a sandbox try; its first change is",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]

    live =
      ctx.workflow
      |> MishkaAutomation.publish_workflow!(opts)
      |> Ash.Changeset.for_update(:update_settings, %{max_run_seconds: 900}, opts)
      |> Ash.update!()

    ctx = Map.put(ctx(ctx), :id, live.id)
    opened = Map.put(live.draft, "limits", %{"max_run_seconds" => 900})
    assert opened |> document() |> Audit.findings(ctx) |> ruled("sandbox") == []

    changed = put_in(opened, ["steps", Access.at(0), "name"], "Another name")
    assert [%{level: :warning}] = changed |> document() |> Audit.findings(ctx) |> ruled("sandbox")
  end

  test "a step that no longer runs the security checks of a pack is seen before publishing",
       ctx do
    opts = [actor: ctx.admin, tenant: ctx.site.id]
    packed = &put_in(@draft, ["steps", Access.at(0), "checks"], &1)
    strict = Packs.ref("content", "strict")

    given = %{project_id: ctx.workflow.project_id, draft: packed.([strict])}
    live = published_workflow!(given, opts)
    ctx = Map.put(ctx(ctx), :id, live.id)
    found = &(&1 |> packed.() |> document() |> Audit.findings(ctx) |> ruled("security_checks"))

    assert found.([strict]) == []
    assert found.([Packs.ref("content", "light")]) == []
    assert [%{level: :warning, node: "fetch", message: message}] = found.([])
    assert unmarked(message) == "This step no longer runs the security checks of Content"
  end

  describe "Automation's piece of the Audit" do
    test "a long address breaks inside its row" do
      url = "https://docs.example.test/" <> String.duplicate("a", 200)

      html =
        render_component(&UIAdapter.Audit.audit_row/1,
          id: "row",
          level: :warning,
          message: "Read it",
          detail: url,
          suggestion: nil,
          part: nil,
          count: 1,
          at: nil,
          select: nil,
          refused: nil,
          fixes: []
        )

      [_row] =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(".min-w-0[class*='overflow-wrap:anywhere'] [data-testid=kind-finding]")
        |> Enum.to_list()

      assert html =~ url
    end
  end

  describe "Lua scripts (#94)" do
    defp lua(id, settings),
      do: %{
        "id" => id,
        "group" => "collect",
        "type" => "script.lua",
        "name" => id,
        "settings" => Map.put(settings, "code", "return 1")
      }

    test "a script with no limits of its own, or asking above the site's, is a warning", ctx do
      draft =
        with_steps([
          lua("bare", %{}),
          lua("greedy", %{"time_limit_ms" => 5000}),
          lua("fitting", %{"time_limit_ms" => 500, "memory_mb" => 8})
        ])

      found =
        draft |> document() |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      assert [%{node: "bare", level: :warning} = bare, %{node: "greedy", level: :warning}] =
               ruled(found, "script")

      assert unmarked(bare.detail) =~ "1,000 ms and 16 MB"
    end

    test "a script on a site that turned Lua off says so, and nothing about its limits", ctx do
      MishkaCmsCore.Settings.put(MishkaAutomation.Script.enabled_key(), false,
        site_id: ctx.site.id
      )

      found =
        with_steps([lua("off", %{"time_limit_ms" => 50_000})])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      assert [%{node: "off", message: "Lua is off on this site"}] = ruled(found, "script")
    end

    test "a group whose Done when is empty, or does not parse, says which, in no language's name",
         ctx do
      for {expression, message} <- [
            {"ok >=", "Its Done when cannot be read"},
            {"", "Its Done when is empty"}
          ] do
        groups = [
          %{
            "key" => "collect",
            "name" => "Collect",
            "x" => 40,
            "y" => 40,
            "mode" => "together",
            "rules" => %{"join" => "script", "join_options" => %{"expression" => expression}}
          },
          Enum.at(@draft["groups"], 1)
        ]

        found = @draft |> Map.put("groups", groups) |> document() |> Audit.findings(ctx(ctx))

        assert [%{container: "collect", level: :error, message: ^message}] =
                 ruled(found, "script")
      end
    end

    test "a Done when in Elixir says where it runs, and is an error until a master turns it on",
         ctx do
      groups = [
        %{
          "key" => "collect",
          "name" => "Collect",
          "x" => 40,
          "y" => 40,
          "mode" => "together",
          "rules" => %{
            "join" => "script",
            "join_options" => %{"expression" => "ok >= 1", "language" => "elixir"}
          }
        },
        Enum.at(@draft["groups"], 1)
      ]

      audit = fn ->
        @draft
        |> Map.put("groups", groups)
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
        |> ruled("script")
        |> Enum.map(&{&1.level, &1.message, &1[:container]})
        |> Enum.sort()
      end

      assert audit.() == [
               {:error, "Elixir is not on for this site", "collect"},
               {:note, "Runs as Elixir", "collect"}
             ]

      MishkaCmsCore.Settings.put("automation.scripts.elixir.sites", [ctx.site.id])

      assert audit.() == [{:note, "Runs as Elixir", "collect"}]
    end

    defp coded(id, code),
      do: %{
        "id" => id,
        "group" => "collect",
        "type" => "script.lua",
        "name" => id,
        "settings" => %{"code" => code, "time_limit_ms" => 500, "memory_mb" => 8}
      }

    defp join(expression),
      do: [
        %{
          "key" => "collect",
          "name" => "Collect",
          "x" => 40,
          "y" => 40,
          "mode" => "together",
          "rules" => %{"join" => "script", "join_options" => %{"expression" => expression}}
        },
        Enum.at(@draft["groups"], 1)
      ]

    test "a script that calls the system or an action it may not call is a warning per call, on its code",
         ctx do
      code = """
      local runs = automation.runs.list({ fields = { "id" } })
      os.execute('ls')
      automation.runs.destroy({ id = 1 })
      return #runs
      """

      found =
        with_steps([coded("calls", code)])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      assert [os, action] = ruled(found, "script")

      assert %{node: "calls", field: "code", level: :warning, group: "Steps"} = os
      assert unmarked(os.message) == "Calls os.execute on line 2, which is not allowed"

      assert unmarked(os.detail) ==
               "The sandbox refuses this call, so the step fails when it gets there."

      assert unmarked(action.message) ==
               "Calls automation.runs.destroy on line 3, which is not allowed"

      assert unmarked(action.detail) =~ "only the actions listed under its code"
    end

    test "a script with what looks like a key in its code is a warning per line that never repeats it",
         ctx do
      code = """
      local token = input().token
      local headers = { ["X-Api-Key"] = "abc-123-typed" }
      local note = 'sk_test_typed_here_1'
      return token
      """

      found =
        with_steps([coded("keyed", code)])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
        |> ruled("script")

      assert Enum.map(found, &unmarked(&1.message)) == [
               "Holds what looks like a key on line 2",
               "Holds what looks like a key on line 3"
             ]

      for finding <- found do
        assert %{node: "keyed", field: "code", level: :warning, group: "Steps"} = finding
        assert finding.suggestion =~ "Keep the key in a connection"
        refute inspect(finding) =~ "typed"
      end
    end

    test "a script whose code does not parse gets no call finding on top", ctx do
      found =
        with_steps([coded("broken", "os.execute(")])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      assert ruled(found, "script") == []
    end

    test "a setting left empty goes by the words over its field, for every step type", ctx do
      words = Map.new(MishkaAutomation.StepType.Human.labels())
      assert words.answered_by == "Who answers its cards"

      for module <- Plugins.all(:step_types),
          settings = Plugins.values(module).settings,
          Code.ensure_loaded?(module) and function_exported?(module, :labels, 0),
          {:error, errors} <- [settings.builder(%{})],
          error <- errors |> List.wrap() |> Fields.plain(settings, module),
          error[:action] in [:required_fields, :not_empty],
          label = module.labels()[error[:field]] do
        assert [%{"message" => message}] = DraftChange.listed([error])
        assert unmarked(message) == "#{label} is required."
      end

      found =
        with_steps([
          %{
            "id" => "ask",
            "type" => "approval",
            "name" => "Ask",
            "settings" => %{"prompt" => "Go?"}
          }
        ])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      refute Enum.any?(found, &(&1.message =~ "Answered by"))
    end

    test "a script with no code is its setting's finding alone, with nothing about its calls",
         ctx do
      found =
        with_steps([coded("empty", "")])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      assert [
               %{
                 node: "empty",
                 level: :error,
                 group: "Steps",
                 message: "Code is required.",
                 field: "code"
               }
             ] = ruled(found, "step_setting")

      assert ruled(found, "script") == []
    end

    test "a Done when calling what the sandbox refuses is a warning on its expression, os.time is not",
         ctx do
      found =
        @draft
        |> Map.put("groups", join("ok >= 1 and os.time() > 0 and os.getenv('HOME') ~= nil"))
        |> document()
        |> Audit.findings(ctx(ctx))

      assert [
               %{
                 container: "collect",
                 field: "join_expression",
                 level: :warning,
                 message: "Calls os.getenv on line 1, which is not allowed"
               }
             ] = ruled(found, "script")
    end

    defp lua_loop(script),
      do:
        @draft["pipes"] ++
          [
            %{
              "from" => "decide",
              "to" => "collect",
              "kind" => "script_loop",
              "max_visits" => 2,
              "script" => script
            }
          ]

    # The findings of the Lua loop from Decide back to Collect, with that pipe's edge id.
    defp loop_findings(ctx, script) do
      document = @draft |> Map.put("pipes", lua_loop(script)) |> document()
      edge = Enum.find(document.edges, &(&1.from == "decide")).id
      {document |> Audit.findings(ctx(ctx)) |> ruled("script"), edge}
    end

    test "a Lua loop with no expression, or one that does not parse, is an error on its pipe",
         ctx do
      for {script, message} <- [
            {"", "Its loop is empty"},
            {"round <", "Its loop cannot be read"},
            {"round -- comment", "Its loop cannot be read"}
          ] do
        assert {[
                  %{
                    edge: edge,
                    field: "script",
                    level: :error,
                    group: "Groups and pipes",
                    message: ^message
                  }
                ], edge} = loop_findings(ctx, script),
               inspect(script)
      end
    end

    test "a Lua loop calling what the sandbox refuses is a warning per call on its expression",
         ctx do
      assert {[
                %{
                  edge: edge,
                  field: "script",
                  level: :warning,
                  message: "Calls os.execute on line 1, which is not allowed",
                  detail: detail
                }
              ], edge} =
               loop_findings(ctx, "round < 2 and os.time() > 0 and os.execute('ls') == nil")

      assert unmarked(detail) =~ "reads only round"
      assert {[], _edge} = loop_findings(ctx, "round < 2 and steps.fetch.output.status == 200")
    end

    test "a Lua loop that reads a name it does not have is a warning on its expression", ctx do
      assert {[
                %{
                  edge: edge,
                  field: "script",
                  level: :warning,
                  group: "Groups and pipes",
                  message: message
                }
              ], edge} = loop_findings(ctx, "rou < 3")

      assert unmarked(message) ==
               "Reads rou, which a loop does not have; it is nil when the run reaches it."

      assert {[], _edge} = loop_findings(ctx, "round < 3")
      assert {[], _edge} = loop_findings(ctx, "math.max(round, 1) < 3 and type(input) == 'table'")
      assert {[], _edge} = loop_findings(ctx, "(function(x) return x < 3 end)(round)")
      assert {[_once], _edge} = loop_findings(ctx, "rou < 3 and rou > 0")
    end

    test "a Done when that reads a name it does not have is a warning on its expression", ctx do
      found =
        @draft |> Map.put("groups", join("oks >= 1")) |> document() |> Audit.findings(ctx(ctx))

      assert [
               %{
                 container: "collect",
                 field: "join_expression",
                 level: :warning,
                 message: message
               }
             ] = ruled(found, "script")

      assert unmarked(message) =~ "Reads oks, which a Done when does not have"

      found =
        @draft |> Map.put("groups", join("ok - refused >= needed")) |> document()

      assert found |> Audit.findings(ctx(ctx)) |> ruled("script") == []
    end

    test "a Done when that does not parse keeps its one error, no call warning on top", ctx do
      found =
        @draft |> Map.put("groups", join("os.time( >")) |> document() |> Audit.findings(ctx(ctx))

      assert [%{container: "collect", level: :error}] = ruled(found, "script")
    end
  end

  test "a step the site never allows is a warning that names its tool, or its kind", ctx do
    draft =
      put_in(@draft, ["steps", Access.at(0)], %{
        "id" => "save",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Save it",
        "settings" => %{"tool" => "knowledge.save", "args" => %{}}
      })

    seen = Map.put(ctx(ctx), :site_id, ctx.site.id)
    never = &(&1 |> document() |> Audit.findings(seen) |> ruled("never_allowed"))

    assert never.(draft) == []

    {:ok, _rule} = MishkaAutomation.block_step("knowledge.*", "A person does it.", opts(ctx))

    assert [%{level: :warning, holds: true, node: "save", message: message, detail: detail}] =
             never.(draft)

    assert message =~ "never allows the tool knowledge.save"
    assert detail =~ "knowledge.*"
    assert detail =~ "A person does it."

    assert never.(@draft) == []
    {:ok, _rule} = MishkaAutomation.block_step("http", "No calls outside.", opts(ctx))
    assert [%{node: "fetch", message: message}] = never.(@draft)
    assert message =~ "never allows this kind of step"

    {_found, read} = queries(fn -> Audit.findings(document(@draft), seen) end)
    refute "mishka_automation_block_rules" in read
  end

  test "a step that runs its own workflow, or one that leads back to it, is a warning", ctx do
    calls = fn id ->
      %{
        "meta" => %{"name" => "Calls"},
        "triggers" => [%{"type" => "manual"}],
        "groups" => [%{"key" => "collect", "name" => "Collect"}],
        "steps" => [typed("sub", "flow.subflow", %{"workflow_id" => id})]
      }
    end

    publish = fn id ->
      published_workflow!(%{project_id: ctx.workflow.project_id, draft: calls.(id)}, opts(ctx))
    end

    letter = %{
      "meta" => %{"name" => "Send the letter"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "collect", "name" => "Collect"}],
      "steps" => [typed("log", "flow.log", %{"message" => "Sent"})]
    }

    [home, other] =
      for _each <- 1..2,
          do:
            published_workflow!(%{project_id: ctx.workflow.project_id, draft: letter}, opts(ctx))

    seen = Map.merge(ctx(ctx), %{site_id: ctx.site.id, id: home.id})

    found = fn id ->
      calls.(id) |> document() |> Audit.findings(seen) |> ruled("called_circle")
    end

    assert [%{level: :warning, node: "sub", message: "It runs this workflow itself"} = own] =
             found.(home.id)

    refute own[:holds]
    assert unmarked(own.detail) =~ "After 3 in a chain the step fails"

    back = publish.(home.id)
    said = "The workflow it runs leads back to this one"
    assert [%{node: "sub", message: ^said}] = found.(back.id)
    assert [%{node: "sub", message: ^said}] = found.(publish.(back.id).id)
    assert found.(other.id) == []
  end

  test "a step whose workflow starts nothing is a warning that names it, and holds the publish unless it is paused",
       ctx do
    letter = %{
      "meta" => %{"name" => "Send the letter"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "collect", "name" => "Collect"}],
      "steps" => [typed("log", "flow.log", %{"message" => "Sent"})]
    }

    child =
      published_workflow!(%{project_id: ctx.workflow.project_id, draft: letter}, opts(ctx))

    seen = Map.merge(ctx(ctx), %{site_id: ctx.site.id, id: ctx.workflow.id})

    runs = fn ->
      settings = %{"workflow_id" => child.id}
      draft = put_in(@draft, ["steps", Access.at(0)], typed("sub", "flow.subflow", settings))
      draft |> document() |> Audit.findings(seen) |> ruled("called_stopped")
    end

    assert runs.() == []

    paused = MishkaAutomation.pause_workflow!(child, %{}, opts(ctx))
    assert [%{level: :warning, holds: false, node: "sub", message: message}] = runs.()
    assert unmarked(message) == ~s(The workflow "Send the letter" it runs is paused)

    MishkaAutomation.archive_workflow!(paused, %{reason: "Old"}, opts(ctx))
    assert [%{level: :warning, holds: true, node: "sub"} = found] = runs.()
    assert unmarked(found.message) == ~s(The workflow "Send the letter" it runs is archived)
    assert found.suggestion =~ "Restore it and turn it on"
    assert found.detail =~ "The workflow is not published until this is solved."

    MishkaAutomation.publish_workflow!(ctx.workflow, %{}, opts(ctx))
    assert [%{detail: detail}] = runs.()
    assert detail =~ "The version that is live stays live, and a new one is not published until"
  end

  test "a step whose tool no run may use here is a warning that names it and where to change it",
       ctx do
    calls = fn tool ->
      put_in(@draft, ["steps", Access.at(0)], %{
        "id" => "save",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Save it",
        "settings" => %{"tool" => tool, "args" => %{}}
      })
    end

    master = create_admin("m#{System.unique_integer([:positive])}@example.com")
    other = %{site_id: create_site!().id, actor: master}
    ours = Map.put(ctx(ctx), :site_id, ctx.site.id)

    stopped = fn seen, tool ->
      tool |> calls.() |> document() |> Audit.findings(seen) |> ruled("tool_stopped")
    end

    save = Tools.of("knowledge.save")
    assert stopped.(ours, save.name) == []

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, save, :ask)
    assert stopped.(ours, save.name) == []

    {:ok, _set} = StandIns.set_tool_policy(ctx.admin, ctx.site.id, save, :never)

    for seen <- [ours, %{ours | actor: master}] do
      assert [%{level: :warning, holds: true, node: "save"} = found] = stopped.(seen, save.name)
      assert found.message == "Its tool knowledge.save is set to Never"
      assert found.suggestion =~ "the tool's Policy tab in Library, Tools"
    end

    # A tool turned off says that, whatever its policy.
    {:ok, _set} = StandIns.set_tool(ctx.admin, ctx.site.id, save, false)
    assert [%{message: message, suggestion: suggestion}] = stopped.(ours, save.name)
    assert message == "Its tool knowledge.save is turned off"
    assert suggestion =~ "Turn it on"

    assert stopped.(other, save.name) == []

    assert [%{message: "No installed extension has its tool shop.refund"}] =
             stopped.(ours, "shop.refund")
  end

  test "another extension's to-do item lands under its own heading and rule", ctx do
    plug_in(ToDo.event(), MishkaAutomation.Test.AuditToDoPlugin)
    found = @draft |> document() |> Audit.findings(ctx(ctx))

    assert [%{group: "Search", level: :error, message: "Give it a page title"}] =
             ruled(found, "seo_title")
  end

  describe "a step that may reach its receiver twice" do
    defp post(extra) do
      Map.merge(
        %{
          "id" => "send",
          "group" => "collect",
          "type" => "http",
          "name" => "Send the order",
          "settings" => %{"url" => "https://example.com/orders", "method" => "POST"}
        },
        extra
      )
    end

    defp repeat_findings(ctx, step),
      do:
        [step, Enum.at(@draft["steps"], 1)]
        |> with_steps()
        |> document()
        |> Audit.findings(ctx(ctx))
        |> ruled("repeat_unsafe")

    test "a POST tried three times to a receiver not known is a warning with its fix", ctx do
      assert [%{level: :warning, node: "send", fixes: [%{fix: "once"}], suggestion: suggestion}] =
               repeat_findings(ctx, post(%{}))

      assert suggestion =~ MishkaAutomation.StepType.repeat_guide()
    end

    test "a step the engine tries once, since a repeat may do its work twice, is no warning",
         ctx do
      ignores = put_in(post(%{})["settings"]["receiver"], "ignores")
      assert MishkaAutomation.StepType.repeat(ignores) == :unsafe
      assert repeat_findings(ctx, ignores) == []

      tool = %{"tool" => "automation:project:destroy", "args" => %{"id" => "{{input.id}}"}}
      call = Map.merge(post(%{}), %{"type" => "cms.tool_call", "settings" => tool})
      assert MishkaAutomation.StepType.repeat(call) == :unsafe
      assert repeat_findings(ctx, call) == []
    end

    test "a step that asks a model has no receiver, so its second try is no warning", ctx do
      ask = %{
        "id" => "ask",
        "group" => "collect",
        "type" => "ai.generate",
        "name" => "Write it",
        "settings" => %{"prompt" => "Write a summary"}
      }

      for type <- ~w(ai.generate ai.extract ai.classify ai.agent ai.compare) do
        assert MishkaAutomation.StepType.repeat(%{ask | "type" => type}) == :keyed
        assert repeat_findings(ctx, %{ask | "type" => type}) == []
      end
    end

    test "a receiver that honours the key, one try or a GET is no warning", ctx do
      honours = put_in(post(%{})["settings"]["receiver"], "honours")
      assert repeat_findings(ctx, honours) == []
      assert repeat_findings(ctx, post(%{"retry" => %{"max_attempts" => 1}})) == []
      assert repeat_findings(ctx, put_in(post(%{})["settings"]["method"], "GET")) == []
    end

    test "Try it once sets its tries to one, and the warning goes", ctx do
      doc =
        [post(%{"retry" => %{"max_attempts" => 3, "backoff_seconds" => 5}})]
        |> with_steps()
        |> document()

      assert {:ops,
              [%{kind: :set_data, id: "send", path: ["retry", "max_attempts"], value: 1}] = ops,
              "Fixed: a step is tried once"} =
               Audit.fix("repeat_unsafe", "once", [{:node, "send"}], doc, ctx(ctx))

      fixed = applied(doc, ops)
      send = Enum.find(fixed.nodes, &(&1.id == "send"))
      assert send.data["retry"] == %{"max_attempts" => 1, "backoff_seconds" => 5}
      assert ruled(Audit.findings(fixed, ctx(ctx)), "repeat_unsafe") == []
    end
  end

  describe "a tool step that hands its tool too little" do
    setup do
      MishkaAutomation.Test.BlogDesk.install!()
    end

    defp input_findings(ctx, tool, args, rule \\ "step_setting") do
      call = %{
        "id" => "make",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Make the post",
        "settings" => %{"tool" => tool, "args" => args}
      }

      [call, Enum.at(@draft["steps"], 1)]
      |> with_steps()
      |> document()
      |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
      |> ruled(rule)
      |> Enum.filter(&(&1.node == "make"))
    end

    test "makes one record each run: a slug with nothing of the run in it is told", ctx do
      made = fn slug ->
        args = %{"title" => "Roundup", "slug" => slug, "content" => "Words"}
        input_findings(ctx, "blog:blog_post:create", args, "same_again")
      end

      assert [%{level: :warning, node: "make", message: message, suggestion: way}] =
               made.("daily-roundup")

      assert unmarked(message) == "Every run would make it with the same slug"
      assert unmarked(way) =~ "daily-roundup-{{run.number}}"
      assert made.("daily-roundup-{{run.number}}") == []
      assert made.("") == []
    end

    test "is an error that names what the tool needs, and not what it fills itself", ctx do
      args = %{"slug" => "{{input.title}}", "content" => "  "}

      assert [%{level: :error, node: "make", field: "settings", message: message}] =
               input_findings(ctx, "blog:blog_post:create", args)

      assert unmarked(message) =~
               "Its tool blog:blog_post:create is not given what it needs: title, content"

      given = %{"title" => "{{input.title}}", "slug" => "a", "content" => "b"}
      assert input_findings(ctx, "blog:blog_post:create", given) == []
    end

    test "names an input the tool does not have, and those it has", ctx do
      args = %{"id" => "{{input.id}}", "input" => %{"title" => "New"}}

      assert [%{level: :error, message: message}] =
               input_findings(ctx, "blog:blog_post:update", args)

      assert unmarked(message) =~
               "Its tool blog:blog_post:update has no input input. It takes: id, "
    end

    test("a tool nobody has says nothing here", ctx,
      do: assert(input_findings(ctx, "blog:gone:create", %{}) == [])
    )
  end

  describe "a tool step whose values fall under a rule" do
    setup do
      MishkaAutomation.Test.BlogDesk.install!()
    end

    defp value_findings(ctx, status, actor) do
      args = %{"title" => "Mugs", "slug" => "mugs", "content" => "a", "status" => status}

      call = %{
        "id" => "make",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Make the post",
        "settings" => %{"tool" => "blog:blog_post:create", "args" => args}
      }

      [call, Enum.at(@draft["steps"], 1)]
      |> with_steps()
      |> document()
      |> Audit.findings(%{actor: actor, site_id: ctx.site.id})
      |> ruled("tool_values")
    end

    test "says before a run that it asks, and that it may when the run gives the value", ctx do
      master = create_admin("m#{System.unique_integer([:positive])}@example.com")

      for actor <- [ctx.admin, master] do
        assert [%{level: :note, node: "make", field: "settings"} = found] =
                 value_findings(ctx, "published", actor)

        assert found.message == "Its tool asks a person first with these values"
        assert unmarked(found.detail) =~ "blog:blog_post:create"
        assert unmarked(found.detail) =~ "status is published, scheduled"

        assert [%{level: :note, message: "Its tool may ask a person first"} = found] =
                 value_findings(ctx, "{{input.status}}", actor)

        assert unmarked(found.detail) =~ "The run gives the value of status."
        assert value_findings(ctx, "draft", actor) == []
      end
    end

    test "says a value a rule never lets through stops every run", ctx do
      :ok = plug_in("hub:rules", MishkaAutomation.Test.AuditNeverScheduled)

      assert [
               %{level: :warning, holds: true, message: "A rule stops its tool with these values"}
             ] =
               value_findings(ctx, "scheduled", ctx.admin)

      assert [%{level: :warning, message: "A rule may stop its tool"}] =
               value_findings(ctx, "{{input.status}}", ctx.admin)
    end

    test "says that a change may ask for the record it finds, whatever it writes", ctx do
      call = %{
        "id" => "make",
        "group" => "collect",
        "type" => "cms.tool_call",
        "name" => "Change the post",
        "settings" => %{
          "tool" => "blog:blog_post:update",
          "args" => %{"id" => "{{input.id}}", "title" => "Mugs"}
        }
      }

      assert [%{level: :note, message: "Its tool may ask a person first"} = found] =
               [call, Enum.at(@draft["steps"], 1)]
               |> with_steps()
               |> document()
               |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
               |> ruled("tool_values")

      assert unmarked(found.detail) =~ "looks at the record the step changes too"
      assert unmarked(found.detail) =~ "status is published, scheduled"
    end
  end

  describe "a workflow that runs in memory" do
    # The mode is the workflow's own, whatever a draft says.
    defp mode_rows(ctx, mode) do
      Ash.Seed.update!(ctx.workflow, %{run_mode: mode})
      other = if mode == :memory, do: "durable", else: "memory"

      @draft
      |> Map.put("limits", %{"run_mode" => other, "level" => 2})
      |> document()
      |> Audit.findings(%{id: ctx.workflow.id, actor: ctx.admin, site_id: ctx.site.id})
      |> Enum.filter(&(&1.group == "Run mode"))
      |> Enum.map(&words_of/1)
    end

    defp memory_rows(ctx, mode \\ :memory),
      do: ctx |> mode_rows(mode) |> Enum.map(&{&1.rule, &1[:node]})

    test "each part that may not run in memory is an error under Run mode, and the site's switch",
         ctx do
      assert memory_rows(ctx) == [
               {"memory_off", nil},
               {"memory_waits", "approve"}
             ]

      {:ok, _on} =
        MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])

      assert memory_rows(ctx) == [{"memory_waits", "approve"}]

      [%{detail: detail, suggestion: suggestion}] =
        ctx |> mode_rows(:memory) |> ruled("memory_waits")

      assert detail =~ "waits for a person"
      assert suggestion =~ "Settings tab"
    end

    test "a site with step plugins is warned they do not run in memory", ctx do
      {:ok, _on} =
        MishkaCmsCore.Settings.put(MishkaAutomation.Memory.sites_key(), [ctx.site.id])

      :ok = plug_in("automation:step:before_run", MishkaAutomation.Test.AuditStepPlugin)

      [warning] = ctx |> mode_rows(:memory) |> ruled("memory_pipeline")

      assert warning.level == :warning
      assert warning.detail =~ "A memory run calls none of them"
    end

    test "a durable workflow has no Run mode finding", ctx do
      assert memory_rows(ctx, :durable) == []
    end
  end

  describe "a workflow that answers an event" do
    @page "cms_core:page:before_create"
    @asked "probe_shop:price:asked"

    defp desk_yes, do: AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})

    defp desk_ask(ctx, prompt \\ "Shall it go on?") do
      settings = %{"prompt" => prompt, "answered_by" => ["user:" <> ctx.admin.id]}
      AnswerDesk.step("ask_me", "approval", settings)
    end

    defp answer_rows(document, ctx) do
      document
      |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
      |> Enum.filter(&(&1.group == "Answer the caller"))
    end

    defp first_error(document, ctx) do
      document
      |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})
      |> Enum.find(&(&1.level == :error))
    end

    defp press_after(document, ctx) do
      %{node: start} = Enum.find(answer_rows(document, ctx), &(&1.rule == "answer_start"))
      viewer = %{actor: ctx.admin, site_id: ctx.site.id}
      Audit.fix("answer_start", "after", [{:node, start}], document, viewer)
    end

    for {what, type, settings} <- [
          {"a time", "delay", %{"seconds" => 1}},
          {"another workflow", "flow.subflow", %{}},
          {"a person", "approval", %{"prompt" => "Go on?"}},
          {"a coding agent", "agent.session", %{}}
        ] do
      @type_of type
      @settings settings
      test "a start that has to wait for #{what} is one row, first, with the start to take",
           ctx do
        AnswerDesk.memory!(ctx.site.id)

        waits =
          @page
          |> AnswerDesk.draft(
            %{"timeout_ms" => 4_000},
            [AnswerDesk.step("nap", @type_of, @settings), desk_yes()],
            [%{"from" => "nap", "to" => "yes"}]
          )
          |> document()

        assert [%{rule: "answer_start", level: :error, node: start, fixes: [fix]} = row] =
                 answer_rows(waits, ctx)

        assert first_error(waits, ctx) == row
        assert Enum.any?(waits.nodes, &(&1.id == start))
        assert unmarked(row.detail) =~ ~s("Nap" waits)
        assert %{fix: "after"} = fix
        assert unmarked(fix.label) == "Start once the page is created instead"
      end
    end

    test "a start with no step yet offers both: to check in memory, or to start once it is done",
         ctx do
      AnswerDesk.memory!(ctx.site.id)
      empty = document(%{AnswerDesk.draft(@page, %{}, [], []) | "groups" => []})

      assert [%{rule: "answer_durable", node: start, fixes: fixes}] = answer_rows(empty, ctx)
      assert ["after", "memory"] = Enum.map(fixes, & &1.fix)

      viewer = %{actor: ctx.admin, site_id: ctx.site.id}

      assert {:ops, ops, _label} =
               Audit.fix("answer_durable", "after", [{:node, start}], empty, viewer)

      assert answer_rows(applied(empty, ops), ctx) == []
    end

    test "one press starts it once the thing is done, and every row of that cause goes", ctx do
      settings = %{
        "timeout_ms" => 900,
        "fallback" => "refuse",
        "refusal" => "Not now.",
        "only_when" => ~s(title contains "sale")
      }

      asks = document(AnswerDesk.draft(@page, settings, [desk_ask(ctx)], []))

      assert {:ops, [op], "Fixed: starts once it is done"} = press_after(asks, ctx)
      after_it = applied(asks, [op])
      assert answer_rows(after_it, ctx) == []

      assert [%{"type" => "event", "settings" => now}] = Document.to_draft(after_it)["triggers"]

      assert now == %{
               "event" => "cms_core:page:after_create",
               "only_when" => ~s(title contains "sale")
             }

      assert {:error, _fixed} =
               Audit.fix("answer_start", "after", [{:node, "main"}], after_it, %{
                 actor: ctx.admin,
                 site_id: ctx.site.id
               })
    end

    test "what reads the event's fields reads them where the other event hands them", ctx do
      BlogDesk.install!()

      condition = %{
        "match" => "all",
        "rules" => [%{"path" => "input.title", "op" => "contains", "value" => "sale"}]
      }

      draft =
        AnswerDesk.draft(
          "blog:post:before_publish",
          %{"only_when" => ~s(title contains "sale" and slug is not "about")},
          [
            AnswerDesk.step("sale", "condition", condition),
            desk_ask(ctx, "Tell the team about {{input.title}} ({{ input.slug }})?")
          ],
          [%{"from" => "sale", "to" => "ask_me", "on" => "true"}]
        )

      asks = document(draft)
      assert {:ops, ops, _label} = press_after(asks, ctx)
      after_it = applied(asks, ops)
      now = Document.to_draft(after_it)

      assert [%{"settings" => %{"event" => "blog:post:published", "only_when" => only}}] =
               now["triggers"]

      assert only == ~s(post.title contains "sale" and post.slug is not "about")
      steps = Map.new(now["steps"], &{&1["id"], &1["settings"]})
      assert [%{"path" => "input.post.title"}] = steps["sale"]["rules"]

      assert steps["ask_me"]["prompt"] ==
               "Tell the team about {{input.post.title}} ({{ input.post.slug }})?"

      found = Audit.findings(after_it, %{actor: ctx.admin, site_id: ctx.site.id})
      assert ruled(found, "input_field") == []
      assert Enum.filter(found, &(&1.group == "Answer the caller")) == []
    end

    test "a step that changes something, with nothing that answers, says the same", ctx do
      settings = %{
        "to" => "user:" <> ctx.admin.id,
        "subject" => "A page",
        "body" => "There is a new page."
      }

      mail = AnswerDesk.step("email_me", "cms.send_email", settings)
      document = document(AnswerDesk.draft(@page, %{}, [mail], []))

      assert [%{rule: "answer_start", fixes: [%{fix: "after"}]} = row] =
               answer_rows(document, ctx)

      assert unmarked(row.detail) =~ ~s("Email_me" does more than read)

      both = document(AnswerDesk.draft(@page, %{}, [mail, desk_yes()], []))
      refute Enum.any?(answer_rows(both, ctx), &(&1.rule == "answer_start"))
    end

    test "is told of a draft that does not build too", ctx do
      empty = AnswerDesk.step("call", "http", %{"url" => "", "method" => "get"})
      pipes = [%{"from" => "call", "to" => "ask_me"}]
      draft = document(AnswerDesk.draft(@page, %{}, [empty, desk_ask(ctx)], pipes))

      assert [%{rule: "answer_start", fixes: [%{fix: "after"}]}] = answer_rows(draft, ctx)
      assert %{rule: "answer_start"} = first_error(draft, ctx)
    end

    test "with no event that tells it is done, the cause comes first and nothing is offered",
         ctx do
      AnswerDesk.open!()
      AnswerDesk.memory!(ctx.site.id)
      answer = AnswerDesk.step("yes", "flow.answer", %{"values" => %{"price" => "3"}})
      pipes = [%{"from" => "ask_me", "to" => "yes"}]
      asks = document(AnswerDesk.draft(@asked, %{}, [desk_ask(ctx), answer], pipes))

      assert [%{rule: "answer_start", fixes: []} = row | rest] = answer_rows(asks, ctx)
      assert [%{rule: "answer_waits", node: "ask_me"}, %{rule: "answer_none"}] = rest

      assert first_error(asks, ctx) == row
      assert row.suggestion =~ "No event tells when this is done"
      assert {:error, _not_offered} = press_after(asks, ctx)
    end

    test "Run it in memory is not offered while another start's step waits for a person", ctx do
      AnswerDesk.memory!(ctx.site.id)
      draft = AnswerDesk.draft(@page, %{}, [desk_yes(), desk_ask(ctx)], [])

      by_hand = %{"key" => "by_hand", "group" => "ask_me", "type" => "manual"}
      two = document(Map.update!(draft, "triggers", &(&1 ++ [by_hand])))

      assert [%{rule: "answer_durable", fixes: [], suggestion: words}] = answer_rows(two, ctx)
      assert words =~ "in a workflow of its own"
    end

    test "offers a durable one to run in memory where a master turned memory runs on", ctx do
      yes = AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
      document = document(AnswerDesk.draft("cms_core:page:before_create", %{}, [yes], []))
      viewer = %{actor: ctx.admin, site_id: ctx.site.id}
      durable = fn -> document |> Audit.findings(viewer) |> ruled("answer_durable") end
      press = &Audit.fix("answer_durable", "memory", [{:node, &1}], document, viewer)

      assert [%{node: start, fixes: [], suggestion: off}] = durable.()
      assert off =~ "go through at once and write nothing down"
      assert off =~ "a master turns them on first"
      assert {:error, _not_offered} = press.(start)

      AnswerDesk.memory!(ctx.site.id)
      assert [%{fixes: [%{fix: "memory", label: "Run it in memory"}]}] = durable.()

      assert {:window, MishkaAutomationWeb.Builder.FormWindow.RunInMemory} = press.(start)
    end

    test "names the live workflow that answers the event already, as a publish would refuse it" do
      yes = AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
      draft = AnswerDesk.draft("cms_core:page:before_create", %{}, [yes], [])
      ctx = AnswerDesk.site!(draft)
      second = document(draft)
      viewer = %{actor: ctx.admin, site_id: ctx.site.id}

      assert [taken] = second |> Audit.findings(viewer) |> ruled("answer_twice")
      assert %{level: :error, group: "Answer the caller", node: start} = taken
      assert Enum.any?(second.nodes, &(&1.id == start))
      assert unmarked(taken.detail) =~ "already answers this event: Banned words"

      own = Map.put(viewer, :id, ctx.workflow.id)
      assert second |> Audit.findings(own) |> ruled("answer_twice") == []

      MishkaAutomation.pause_workflow!(ctx.workflow, actor: ctx.admin, tenant: ctx.site.id)
      assert second |> Audit.findings(viewer) |> ruled("answer_twice") == []
    end

    test "tells what is wrong with the start beside another step's empty setting" do
      yes = AnswerDesk.step("yes", "flow.answer", %{"values" => %{"allow" => "yes"}})
      event = "cms_core:page:before_create"
      ctx = AnswerDesk.site!(AnswerDesk.draft(event, %{}, [yes], []))

      empty = AnswerDesk.step("call", "http", %{"url" => "", "method" => "get"})

      found =
        event
        |> AnswerDesk.draft(%{"timeout_ms" => 4_000}, [empty, yes], [
          %{"from" => "call", "to" => "yes"}
        ])
        |> document()
        |> Audit.findings(%{actor: ctx.admin, site_id: ctx.site.id})

      assert [%{node: "call"} | _more] = ruled(found, "step_setting")

      for rule <- ["answer_durable", "answer_time", "answer_twice"] do
        assert [%{node: "" <> _start, level: :error}] = ruled(found, rule), rule
      end
    end
  end

  describe "a start that leads nowhere by a pipe" do
    @alone [%{"key" => "start", "name" => "Start"} | @draft["groups"]]

    test "is said, and joined to the one group nothing leads to, in one step", ctx do
      doc = @draft["steps"] |> with_steps(@alone) |> document()

      assert [%{level: :warning, container: "start", fixes: [%{fix: "join"}]} = found] =
               ruled(Audit.findings(doc, ctx(ctx)), "start_alone")

      assert found.detail =~ "A run begins at Collect all the same"

      # The card of what a publish needs, and the note of where a run ends, say the same.
      rows = Audit.findings(doc, ctx(ctx))
      assert [%{level: :note, message: said}] = ruled(rows, "ready_groups")
      assert said =~ "no way in or out yet"
      refute Enum.any?(ruled(rows, "no_way_out"), &(&1.container == "start"))

      assert {:ops, [%{kind: :add_edge, item: %{"from" => "start", "to" => "collect"}}] = ops, _} =
               Audit.fix("start_alone", "join", [{:container, "start"}], doc, ctx(ctx))

      joined = applied(doc, ops)
      assert ruled(Audit.findings(joined, ctx(ctx)), "start_alone") == []
      assert [%{level: :ok}] = ruled(Audit.findings(joined, ctx(ctx)), "ready_groups")
      assert Document.marks(doc, %{}) != Document.marks(joined, %{})

      assert {:error, _fixed_already} =
               Audit.fix("start_alone", "join", [{:container, "start"}], joined, ctx(ctx))
    end

    test "leads to the group nothing leads to, also when another was made first", ctx do
      groups = [hd(@alone) | Enum.reverse(@draft["groups"])]
      doc = @draft["steps"] |> with_steps(groups) |> document()

      assert [%{detail: detail}] = ruled(Audit.findings(doc, ctx(ctx)), "start_alone")
      assert detail =~ "only because that group was made first"

      assert {:ops, [%{item: %{"from" => "start", "to" => "collect"}}], _label} =
               Audit.fix("start_alone", "join", [{:container, "start"}], doc, ctx(ctx))
    end

    test "is no finding while its group holds a step, a pipe leaves it or nothing is built yet",
         ctx do
      piped = [%{"from" => "start", "to" => "collect"} | @draft["pipes"]]

      for doc <- [
            document(@draft),
            @draft["steps"] |> with_steps(@alone, piped) |> document(),
            [] |> with_steps([hd(@alone)], []) |> document()
          ],
          do: assert(ruled(Audit.findings(doc, ctx(ctx)), "start_alone") == [])
    end
  end
end
