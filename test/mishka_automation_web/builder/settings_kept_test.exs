# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Builder.SettingsKeptTest do
  @moduledoc """
  A change of one setting in the Step tab's Setup leaves every other setting of the step as it was:
  for every step type a person adds, with all its settings filled, and for every step of every
  template, whose settings leave out what their type gives itself. What is compared is what the
  engine reads: the settings built with the type's own module, so a key left out and its default
  are the same.

  A step type or a template with no row in this file's tables fails the test that names it.
  """
  # serve_localhost!/1 caches the master site and marks the CMS installed for the whole node.
  use MishkaAutomation.ConnCase, async: false

  import MishkaCmsCore.Test.Admin

  alias MishkaAutomation.Builder.{ConditionSetup, StepSetup, Typed}
  alias MishkaAutomation.{Plugins, Shapes, StepFamily}
  alias MishkaAutomation.Test.{BlogDesk, DocumentDesk}
  alias MishkaAutomationWeb.Routes
  alias MishkaCmsBuilder.DocumentSession
  alias MishkaCmsBuilder.States.EditorSessionState
  alias MishkaCmsCore.Accounts.AdminSite
  alias MishkaCmsCore.Install.Extensions

  @moduletag :capture_log

  defmodule Switches do
    @moduledoc "The settings of a step type with a switch that is on unless it is turned off."
    use GuardedStruct

    guardedstruct authorized_fields: true do
      field :text, String.t(), derives: "validate(optional=[string])"
      field :loud, boolean(), default: true, derives: "validate(boolean)"
      field :quick, boolean(), default: false, derives: "validate(boolean)"
    end
  end

  @call %{
    "job" => "writing",
    "effort" => "low",
    "instructions" => "Plain words.",
    "prompt" => "Read {{input.text}}",
    "max_tokens" => 900,
    "skills" => ["house-style"]
  }

  @fields [
    %{"name" => "title", "help" => "Its title.", "most" => 160},
    %{"name" => "note", "kind" => "text", "needed" => false, "help" => ""},
    %{"name" => "urgency", "choices" => "low, high"},
    %{"name" => "points", "kind" => "list", "needed" => true}
  ]

  @card %{
    "prompt" => "Is it right?",
    "title" => "The draft",
    "subject" => "Send it",
    "body" => "Written today",
    "look_text" => "{{input.text}}",
    "look_code" => "{}",
    "answered_by" => ["role:editor", "permission:admin:dashboard:automation:*"],
    "timeout_hours" => 12,
    "on_timeout" => "fail"
  }

  @mine %{
    "work" => "mine",
    "agent" => "opencode",
    "hours" => 4,
    "if_off" => "api",
    "trusted" => true
  }

  @settings %{
    "ai.generate" => Map.merge(@call, %{@mine | "if_off" => "stop"}),
    "ai.extract" =>
      @call |> Map.merge(@mine) |> Map.merge(%{"fields" => @fields, "heading" => "title"}),
    "ai.answer" =>
      @call
      |> Map.delete("prompt")
      |> Map.merge(%{
        "question" => "{{input.question}}",
        "sources" => "{{steps.find.output.hits}}"
      }),
    "ai.classify" =>
      Map.merge(@call, %{
        "labels" => [
          %{"key" => "refund", "means" => "Money back"},
          %{"key" => "question", "means" => "Something else"}
        ],
        "unsure" => false
      }),
    "ai.compare" =>
      @call
      |> Map.delete("job")
      |> Map.merge(%{
        "candidates" => [%{"job" => "writing"}, %{"job" => "hardest"}],
        "rubric" => "The shortest.",
        "judge_sees_models" => true,
        "judge_max_tokens" => 700
      }),
    "ai.agent" =>
      Map.merge(@call, %{
        "tools" => ["knowledge.search"],
        "ask_before" => ["knowledge.search"],
        "rounds" => 4,
        "max_tool_calls" => 9,
        "max_minutes" => 5,
        "max_cost" => 0.5,
        "answered_by" => ["role:editor"],
        "timeout_hours" => 3,
        "fields" => @fields
      }),
    "approval" => @card,
    "question" =>
      Map.put(@card, "form", %{
        "fields" => [
          %{
            "name" => "size",
            "label" => "Size",
            "type" => "select",
            "required" => true,
            "help" => "As on the box.",
            "options" => [
              %{"value" => "s", "label" => "Small"},
              %{"value" => "l", "label" => "Large"}
            ]
          },
          %{
            "name" => "count",
            "label" => "Count",
            "type" => "integer",
            "required" => false,
            "min" => 1,
            "max" => 9,
            "default" => 2
          }
        ]
      }),
    "condition" => %{
      "match" => "all",
      "rules" => [
        %{"path" => "steps.count.output.count", "op" => "gt", "value" => 0},
        %{"path" => "input.paid", "op" => "eq", "value" => true},
        %{"path" => "input.kind", "op" => "one_of", "value" => ["a", "b"]},
        %{"path" => "input.name", "op" => "not_empty"}
      ]
    },
    "delay" => %{"mode" => "until", "seconds" => 30, "until" => "08:30"},
    "http" => %{
      "method" => "POST",
      "connection" => "Gone service",
      "url" => "/orders/{{input.id}}",
      "headers" => %{"Accept" => "text/plain"},
      "body" => "{\"id\": \"{{input.id}}\"}",
      "timeout_ms" => 2000,
      "expect_status" => [200, 404],
      "receiver" => "honours"
    },
    "health_check" => %{
      "url" => "https://example.com",
      "expect_status" => [200, 204],
      "max_latency_ms" => 900,
      "described" => true,
      "contains" => "fine",
      "timeout_ms" => 3000
    },
    "knowledge.save" => %{
      "title" => "Today",
      "text" => "{{input.text}}",
      "link" => "https://example.com",
      "tags" => ["a", "b"],
      "scope" => "site",
      "memory_id" => "0199b1f0-0000-7000-8000-000000000001"
    },
    "knowledge.read_file" => %{"file" => "{{input.file}}"},
    "knowledge.search" => %{
      "query" => "{{input.text}}",
      "widest" => "project",
      "limit" => 3,
      "memory_ids" => ["0199b1f0-0000-7000-8000-000000000001"]
    },
    "flow.log" => %{"level" => "error", "message" => "It is {{input.text}}"},
    "flow.answer" => %{"values" => %{"id" => "{{input.id}}", "said" => "accepted"}},
    "cms.notify" => %{"to" => ["role:editor"], "title" => "Look", "text" => "It is here."},
    "cms.send_email" => %{"to" => "a@example.com", "subject" => "Hello", "body" => "It is here."},
    "cms.send_message" => %{
      "channel" => "gone-channel",
      "to" => "+100",
      "subject" => "Hello",
      "text" => "It is here."
    },
    "slack.send_message" => %{
      "room" => "room.gone",
      "text" => "It is here.",
      "button" => "Open it",
      "button_url" => "https://example.com"
    },
    "telegram.send_message" => %{
      "room" => "room.gone",
      "text" => "It is here.",
      "button" => "Open it",
      "button_url" => "https://example.com"
    },
    "script.lua" => %{"code" => "return 1", "time_limit_ms" => 500, "memory_mb" => 16},
    "signal" => %{"name" => "order.paid", "data" => %{"id" => "{{input.id}}", "count" => 2}},
    "flow.subflow" => %{
      "workflow_id" => "0199b1f0-0000-7000-8000-000000000002",
      "input" => %{"id" => "{{input.id}}"}
    },
    "cms.tool_call" => %{
      "tool" => "blog:blog_post:create",
      "args" => %{"title" => "{{input.title}}", "status" => "draft"},
      "answered_by" => ["role:editor"],
      "about" => "The new {{input.title}}",
      "since" => "{{input.since}}",
      "by" => "published_at",
      "older_than_days" => 30,
      "order" => "oldest",
      "limit" => 20
    },
    "github.pull_request" => %{
      "connection" => "Gone service",
      "repository" => "octo-org/site",
      "branch" => "{{input.branch}}",
      "tree" => "{{input.tree}}",
      "base" => "next",
      "title" => "The cart",
      "body" => "It lost its lines.",
      "issue" => "12",
      "draft" => false
    },
    "team.give" => %{
      "team_id" => "0199b1f0-0000-7000-8000-000000000002",
      "text" => "Answer {{input.title}}",
      "hours" => 5
    },
    "agent.session" => %{
      "task" => "Read {{input.title}}",
      "input" => [%{"name" => "rows", "value" => "{{input.lines}}"}],
      "fields" => [
        %{"name" => "best", "kind" => "number", "needed" => false, "help" => "In euros"}
      ],
      "connection" => "Code",
      "repository" => "octo-org/site",
      "checks" => ["test"],
      "agent" => "opencode",
      "rounds" => 3,
      "hours" => 5,
      "trusted" => true,
      "title" => "{{input.title}}",
      "from" => "{{input.branch}}",
      "outside" => "{{input.outside}}",
      "choices" => "{{input.how}}"
    },
    "github.open_work" => %{
      "connection" => "Gone service",
      "repository" => "octo-org/site",
      "title" => "{{input.title}}",
      "issue" => "12"
    },
    "github.pull_news" => %{
      "connection" => "Gone service",
      "repository" => "octo-org/site",
      "event" => "{{input}}"
    },
    "github.issue" => %{
      "connection" => "Gone service",
      "repository" => "octo-org/site",
      "issue" => "{{input.issue}}"
    },
    "for_each" => %{"items" => "input.lines", "times" => 3},
    "join" => %{
      "join" => "count",
      "on_failure" => "continue",
      "count" => 2,
      "max_parallel" => 4,
      "max_items" => 50,
      "time_limit_seconds" => 60,
      "lane" => "slow",
      "retry" => %{"times" => 2},
      "join_options" => %{"expression" => "true"},
      "failure_options" => %{"note" => "x"}
    },
    "data.transform" => %{
      "set" => %{
        "count" => %{"length" => "input.items"},
        "title" => %{"cut" => "input.title", "most" => 60}
      }
    }
  }

  @other_settings [
    {"condition", %{"match" => "all", "script" => "input.total > 1", "language" => "lua"}}
  ]

  @change %{
    "ai.generate" => {"effort", "high"},
    "ai.extract" => {"effort", "high"},
    "ai.answer" => {"effort", "high"},
    "ai.classify" => {"effort", "high"},
    "ai.compare" => {"effort", "high"},
    "ai.agent" => {"effort", "high"},
    "condition" => {"match", "any"},
    "script.lua" => {"memory_mb", "32"},
    "approval" => {"settings", {"title", "Another title"}},
    "question" => {"settings", {"title", "Another title"}},
    "delay" => {"settings", {"seconds", "45"}},
    "http" => {"settings", {"timeout_ms", "4000"}},
    "health_check" => {"settings", {"timeout_ms", "4000"}},
    "knowledge.read_file" => {"settings", {"file", "{{input.other}}"}},
    "knowledge.save" => {"settings", {"title", "Another title"}},
    "knowledge.search" => {"settings", {"limit", "5"}},
    "flow.log" => {"settings", {"message", "Another text"}},
    "flow.answer" => {"settings", {"values", "{\"id\": 1}"}},
    "cms.notify" => {"settings", {"title", "Another title"}},
    "cms.send_email" => {"subject", "Another title"},
    "cms.send_message" => {"settings", {"subject", "Another title"}},
    "slack.send_message" => {"settings", {"text", "Another text"}},
    "telegram.send_message" => {"settings", {"text", "Another text"}},
    "signal" => {"settings", {"name", "order.sent"}},
    "flow.subflow" => {"settings", {"input", "{\"id\": 1}"}},
    "cms.tool_call" => {"settings", {"limit", "7"}},
    "agent.session" => {"task", "Another task"},
    "team.give" => {"settings", {"text", "Another text"}},
    "github.pull_request" => {"title", "Another title"},
    "github.open_work" => {"settings", {"title", "Another title"}},
    "github.issue" => {"settings", {"issue", "14"}},
    "github.pull_news" => {"settings", {"event", "{{input.call}}"}},
    "for_each" => {"settings", {"items", "input.others"}},
    "join" => {"settings", {"max_items", "70"}},
    "data.transform" => :nothing
  }

  @answers %{
    "watch_site" => %{"expect_status" => "200, 204", "contains" => "fine", "timeout_hours" => 4},
    "call_after_approval" => %{},
    "check_addresses" => %{"contains" => "fine"},
    "welcome_email" => %{},
    "daily_digest" => %{},
    "nightly_cve_check" => %{},
    "save_article" => %{"reach" => "site", "voice" => "We sell mugs."},
    "meeting_notes" => %{"reach" => "workflow"},
    "ask_notes" => %{},
    "share_post" => %{"channel" => "gone-channel"},
    "share_mastodon" => %{"visibility" => "unlisted"},
    "check_receipts" => %{"operation" => "runtime:redirect:create", "by" => "anyone"},
    "url_to_draft" => %{"voice" => "Warm and plain."},
    "moderate_comments" => %{"voice" => "We sell mugs."},
    "translate_docs" => %{"language" => "fr"},
    "newsletter_draft" => %{},
    "refresh_post" => %{},
    "site_audit" => %{},
    "tag_tickets" => %{"topics" => "bill, bug"},
    "release_notes" => %{},
    "review_pull" => %{},
    "post_deploy" => %{"expect_status" => "200, 204", "contains" => "fine"},
    "dedupe" => %{},
    "issue_to_pr" => %{"budget" => 7, "day_limit" => 3, "voice" => "Tests matter most."},
    "cve_watch" => %{},
    "pr_babysitter" => %{"budget" => 7, "day_limit" => 3, "voice" => "Short."}
  }

  setup :serve_localhost!

  setup %{site: site} do
    BlogDesk.install!()
    DocumentDesk.install!()
    :ok = Extensions.mark_installed!(site.id, :mishka_automation, "0.0.1")
    {:ok, _} = MishkaCmsCore.Settings.put("site.languages", ["en", "de", "fr"], site_id: site.id)
    master = create_admin("settings-kept@example.com")
    AdminSite.keep(master, site.id)
    admin = create_user_with_permissions!(["admin:dashboard:automation:*"], site_id: site.id)
    opts = [actor: admin, tenant: site.id]
    project = create_project!(%{name: "Desk"}, opts)

    on_exit(fn ->
      for token <- EditorSessionState.tokens(),
          match?({:ok, _session}, DocumentSession.fetch(token)),
          do: DocumentSession.close(token)
    end)

    %{
      conns: %{
        master: log_in(build_conn_for_host(), master),
        admin: log_in(build_conn_for_host(), admin)
      },
      project: project,
      opts: opts
    }
  end

  defp added_by_a_person do
    for module <- Plugins.all(:step_types),
        info = module.info(),
        not StepFamily.made?(info),
        info.settings != nil,
        do: info.key
  end

  test "the table has every step type a person adds" do
    types = added_by_a_person()
    assert types -- Map.keys(@settings) == []
    assert types -- Map.keys(@change) == []
  end

  test "the table has every template" do
    assert Enum.map(Plugins.all(:templates), &Plugins.key/1) -- Map.keys(@answers) == []
  end

  # One test each, so a broken one is named and none waits for the others.
  describe "a change of one setting keeps the others:" do
    for {type, settings} <- Enum.group_by(Enum.sort(@settings) ++ @other_settings, &elem(&1, 0)) do
      @tag kept: Enum.map(settings, &elem(&1, 1))
      test "the step type #{type}", %{kept: settings} = ctx do
        for filled <- settings, who <- [:admin, :master] do
          assert {who, changed(ctx, ctx.conns[who], step(unquote(type), filled))} == {who, []}
        end
      end
    end

    for key <- Map.keys(@answers) do
      test "the template #{key}", ctx do
        for step <- template_steps(ctx, unquote(key)) do
          assert {step["id"], changed(ctx, ctx.conns.admin, step)} == {step["id"], []}
        end
      end
    end
  end

  test "a switch that is on unless turned off opens on, and stays off once it is turned off" do
    assert Typed.chosen(%{"text" => "a"}, Switches) == %{"text" => "a", "loud" => true}
    assert Typed.chosen(%{"loud" => false}, Switches) == %{"loud" => false}

    typed = %{"settings" => %{"text" => "b", "loud" => "false", "quick" => "false"}}
    defaults = %{settings_module: Switches, settings: %{"text" => "a"}}

    assert [%{"path" => ["settings"], "value" => %{"text" => "b", "loud" => false}}] =
             Typed.ops(StepSetup, "it", typed, defaults)
  end

  test "a rule's value left as it is drawn is the value it was, and one typed anew is its text" do
    held = [
      %{"path" => "input.total", "op" => "gt", "value" => 0},
      %{"path" => "input.total", "op" => "lt", "value" => 10}
    ]

    rules = fn values ->
      Typed.setup_values(ConditionSetup, %{"rules" => held}).rules
      |> Enum.with_index(&{to_string(&2), Map.merge(&1, Enum.at(values, &2))})
      |> Map.new()
    end

    kept = fn values ->
      typed = %{"match" => "all", "rules" => rules.(values)}

      [%{"value" => %{"rules" => rules}}] =
        Typed.ops(ConditionSetup, "it", typed, %{settings: %{"rules" => held}})

      for rule <- rules, do: rule["value"]
    end

    assert kept.([%{}, %{}]) == [0, 10]
    assert kept.([%{"path" => "input.count"}, %{"op" => "lte"}]) == [0, 10]
    assert kept.([%{"value" => "5"}, %{}]) == ["5", 10]
  end

  test "an expression stays until the form is given its first rule" do
    settings = %{"match" => "all", "script" => "input.total > 1", "language" => "lua"}
    ops = &Typed.ops(ConditionSetup, "it", &1, %{settings: settings})
    rule = %{"path" => "input.total", "op" => "gt", "value" => "1"}

    assert [%{"value" => kept}] = ops.(%{"match" => "any"})
    assert kept == %{settings | "match" => "any"}

    assert [%{"value" => ruled}] = ops.(%{"match" => "all", "rules" => %{"0" => rule}})
    assert ruled == %{"match" => "all", "rules" => [rule]}
  end

  defp step(type, settings),
    do: %{"id" => "it", "type" => type, "name" => "It", "settings" => settings}

  defp template_steps(ctx, key) do
    made =
      MishkaAutomation.create_from_template!(
        key,
        %{answers: Map.fetch!(@answers, key), project_id: ctx.project.id},
        ctx.opts
      )

    made.draft["steps"]
  end

  # The settings the change took away or changed, but the one it was made in, as
  # `{key, before, after}`.
  defp changed(ctx, conn, %{"id" => id, "type" => type} = step) do
    workflow = workflow!(ctx, Map.put(step, "group", "main"))
    {:ok, view, _html} = live(conn, Routes.builder_path(workflow.id, step: id))
    render_async(view)

    {key, params} = asked(Map.fetch!(@change, type))
    page = view |> form("#step-setup-#{id}-form", %{"form" => params}) |> render_change()
    refute page =~ "must be plain text", "#{type}: a setting as it was made is refused"

    was = built(type, step["settings"])
    now = built(type, saved(view, workflow))
    if key, do: refute(was[key] == now[key], "#{type}: #{key} was not changed")

    for name <- Enum.uniq(Map.keys(was) ++ Map.keys(now)),
        name != key,
        was[name] != now[name],
        do: {name, was[name], now[name]}
  end

  defp asked(:nothing), do: {nil, %{}}
  defp asked({"settings", {key, value}}), do: {key, %{"settings" => %{key => value}}}
  defp asked({key, value}), do: {key, %{key => value}}

  defp workflow!(ctx, step) do
    draft = %{
      "meta" => %{"name" => "Desk"},
      "triggers" => [%{"type" => "manual"}],
      "groups" => [%{"key" => "main", "name" => "Main"}],
      "steps" => [step]
    }

    create_workflow!(%{project_id: ctx.project.id, draft: draft}, ctx.opts)
  end

  # The page takes the change, saves it in a task, and saves again what came meanwhile.
  defp saved(view, workflow) do
    render(view)
    render_async(view)
    render_async(view)

    {:ok, saved} =
      Ash.get(MishkaAutomation.Workflow, workflow.id, action: :read_any, authorize?: false)

    [step] = saved.draft["steps"]
    step["settings"]
  end

  defp built(type, settings) do
    {:ok, module} = Plugins.fetch(:step_types, type)

    case Plugins.values(module).settings.builder(settings) do
      {:ok, built} -> Shapes.to_data(built)
      {:error, errors} -> Map.put(settings, "refused", errors)
    end
  end
end
