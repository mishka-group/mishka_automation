# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Test.FilledSteps do
  @moduledoc """
  The settings of every step type a person adds, each filled in full, by the type's key: for the
  tests that hold for all of them. `MishkaAutomationWeb.Builder.SettingsKeptTest` fails when a new step
  type has no row here.
  """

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
    "picture" => "{{input.relative_path}}",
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
        "picture" => "{{input.id}}",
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
    "discord.send_message" => %{
      "room" => "room.gone",
      "text" => "It is here.",
      "button" => "Open it",
      "button_url" => "https://example.com"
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
    "team.give" => %{
      "team_id" => "0199b1f0-0000-7000-8000-000000000002",
      "text" => "Answer {{input.title}}",
      "hours" => 5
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
      "leave_refused" => "ask",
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
      "lessons" => false,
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
    "github.flaky_tests" => %{
      "connection" => "Gone service",
      "repository" => "octo-org/site",
      "hours" => 24
    },
    "github.new_issue" => %{
      "connection" => "Gone service",
      "repository" => "octo-org/site",
      "event" => "{{input}}",
      "each_writer" => 5,
      "each_day" => 30,
      "letters" => 4000
    },
    "github.held_issues" => %{"answer" => "check"},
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

  @doc "The settings by step type."
  @spec settings() :: %{String.t() => map()}
  def settings, do: @settings
end
