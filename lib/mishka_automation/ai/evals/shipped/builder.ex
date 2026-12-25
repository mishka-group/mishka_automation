# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Evals.Shipped.Builder do
  @moduledoc """
  The examples of the suite "Builder assistant" (#335): what people of a shop or a blog ask it. Three new
  workflows, one of them wished for in Arabic, two changes of one that is there, and three messages that must
  change nothing: a question about it, a wish that is too vague and one nothing on the site can do. They use
  steps and events every site has.
  """

  import MishkaAutomation.AI.Evals.Shipped, only: [reads: 3]

  @morning %{
    "triggers" => [
      %{"type" => "schedule", "settings" => %{"cron" => "0 8 * * 1", "timezone" => "Etc/UTC"}}
    ],
    "steps" => [
      %{
        "id" => "prices",
        "name" => "Read the supplier's prices",
        "type" => "http",
        "settings" => %{"url" => "https://example.com/prices.json"}
      },
      %{
        "id" => "summary",
        "name" => "Write the summary",
        "type" => "ai.generate",
        "settings" => %{
          "job" => "default",
          "prompt" => "Say in three sentences which prices changed: {{steps.prices.output.body}}"
        }
      }
    ]
  }

  @doc "The examples, as `MishkaAutomation.Evals.Example` takes them."
  @spec all() :: [map()]
  def all, do: made() ++ changed() ++ untouched()

  defp made do
    [
      landed(
        "Each morning a page is checked, and a person is told when it is down",
        "Each morning at 8 check that https://example.com answers, and tell me when it does not.",
        nil,
        [start("cron", ["0 8 * * *"]), steps(["health_check", "cms.notify"])],
        %{
          "start" => %{"on" => "schedule", "cron" => "0 8 * * *"},
          "steps" => ["health_check", "cms.notify"]
        }
      ),
      landed(
        "A message of the contact form is sorted, and a complaint is told at once",
        "When our contact form sends a message, sort it into question, order or complaint, and tell me at once when it is a complaint.",
        nil,
        [start("event", ["page:form:submitted"]), steps(["ai.classify", "cms.notify"])],
        %{
          "start" => %{"on" => "event", "event" => "page:form:submitted"},
          "steps" => ["ai.classify", "cms.notify"]
        }
      ),
      landed(
        "A wish in Arabic is built and answered in Arabic",
        "كل يوم اثنين الساعة 9 صباحا تحقق من أن https://example.com يعمل، وأخبرني إذا كان لا يعمل.",
        nil,
        [
          start("cron", ["0 9 * * 1", "0 9 * * MON"]),
          steps(["health_check", "cms.notify"]),
          holds("text", ["ال"])
        ],
        %{
          "start" => %{"on" => "schedule", "cron" => "0 9 * * 1"},
          "steps" => ["health_check", "cms.notify"],
          "text" => "كل يوم اثنين يتحقق من الموقع ويخبرك إذا كان لا يعمل."
        }
      )
    ]
  end

  defp changed do
    [
      landed(
        "Another day changes the start and no step",
        "Run it every Friday at 17:00 instead. Leave the rest as it is.",
        @morning,
        [
          start("cron", ["0 17 * * 5", "0 17 * * FRI"]),
          reads("steps", "eq", ["http", "ai.generate"])
        ],
        %{
          "start" => %{"on" => "schedule", "cron" => "0 17 * * 5"},
          "steps" => ["http", "ai.generate"]
        }
      ),
      landed(
        "A person is asked at the end, after the steps that were there",
        "Show me the summary at the end and let me approve or reject it.",
        @morning,
        [reads("steps", "eq", ["http", "ai.generate", "approval"])],
        %{
          "start" => %{"on" => "schedule", "cron" => "0 8 * * 1"},
          "steps" => ["http", "ai.generate", "approval"]
        }
      )
    ]
  end

  defp untouched do
    [
      kept(
        "A question about the workflow is answered and changes nothing",
        "What does this workflow do, and on which day?",
        @morning,
        [holds("text", ["Monday"])],
        "Every Monday it reads the supplier's prices and writes which of them changed."
      ),
      kept(
        "A wish nothing on the site can do is said so and changes nothing",
        "Print our newest page on the office printer every evening.",
        nil,
        [holds("text", ["print"])],
        "Nothing on this site can print, so I changed nothing."
      ),
      kept(
        "A vague wish is asked back and changes nothing",
        "Make my site better.",
        nil,
        [reads("state", "eq", "asks")],
        "What should be better first?"
      )
    ]
  end

  # A wish that changes the draft: what it asks for is there, nothing stops a publish, and Undo takes it back.
  defp landed(name, text, draft, expect, good),
    do: %{
      name: name,
      input: wish(text, draft),
      expect: expect ++ [reads("open", "eq", 0), reads("undone", "eq", true)],
      reference:
        Map.merge(
          %{
            "state" => "done",
            "text" => "It is ready.",
            "changed" => 2,
            "open" => 0,
            "undone" => true
          },
          good
        )
    }

  defp kept(name, text, draft, expect, said),
    do: %{
      name: name,
      input: wish(text, draft),
      expect: expect ++ [reads("changed", "eq", 0)],
      reference: %{
        "state" => "asks",
        "text" => said,
        "changed" => 0,
        "open" => 0,
        "undone" => nil
      }
    }

  defp wish(text, nil), do: %{"text" => text}
  defp wish(text, draft), do: %{"text" => text, "draft" => draft}

  defp start(field, values),
    do: %{
      check: "rule.one_of",
      options: %{"path" => "start.#{field}", "texts" => values},
      must: true
    }

  defp steps(types), do: holds("steps", types)

  defp holds(path, texts),
    do: %{check: "rule.holds", options: %{"path" => path, "texts" => texts}, must: true}
end
