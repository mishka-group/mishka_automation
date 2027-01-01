# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Template.CveWatch do
  @moduledoc """
  "CVE watch" (#40): on its schedule it reads the advisories GitHub matched to the lock files of a
  repository (its Dependabot alerts), and gives a coding agent the task to fix the packages, unless an
  open task or pull request is about that already (`MishkaAutomation.Coding.Hosts.GitHub.OpenWork`).
  What passes the site's checks becomes a draft pull request once a person said yes.

  A night with no advisory ends on a log line. The advisories reach the agent as values of its task, not
  as its words.
  """

  alias MishkaAutomation.Template.GitHub

  defmodule Asks do
    @moduledoc "Its questions: the repository, how bad an advisory must be and when it looks."
    use GuardedStruct,
      fragments: [
        MishkaAutomation.Template.GitHub.Asks,
        MishkaAutomation.Template.Asks.Schedule
      ]

    alias MishkaAutomation.Template.Questions

    guardedstruct authorized_fields: true, main_validator: {__MODULE__, :check} do
      field :severity, String.t(),
        default: "high",
        derives: "sanitize(trim) validate(enum=String[low::medium::high::critical])",
        doc: "The mildest advisory that counts."

      field :how_often, String.t(),
        default: "day",
        derives: "sanitize(trim) validate(string, regex=^(15m|hour|day|week|cron)$)"
    end

    @doc false
    def check(attrs), do: Questions.check_schedule(attrs)
  end

  use MishkaAutomation.Template,
    key: "cve_watch",
    label: "CVE watch",
    summary: "Matches advisories to the lock files and ends in a pull request.",
    settings: Asks,
    group: "Engineering",
    source: "Engineering",
    icon: "shield",
    tint: :lavender,
    needs: [
      %{
        kind: :connection,
        name: "GitHub",
        help:
          "To read the advisories and open the pull request: the address https://api.github.com and a token that may read Dependabot alerts, Contents and Issues, and write Pull requests",
        connection_kind: "github"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @impl true
  def setup_keys(context) do
    [
      GitHub.repo_key(),
      [
        name: :severity,
        type: :select,
        options: [
          {gettext("Critical"), "critical"},
          {gettext("High and critical"), "high"},
          {gettext("Medium and worse"), "medium"},
          {gettext("Every one"), "low"}
        ],
        label: gettext("How bad must an advisory be?")
      ],
      GitHub.connection_key(context, ["github"])
    ] ++ Questions.schedule_keys(context)
  end

  @impl true
  def describe(answers) do
    gettext(
      "{$when} it reads the advisories for {$repo} and has a coding agent fix the packages.",
      when: Questions.schedule_words(answers),
      repo: answers.repo
    )
  end

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label, "description" => describe(answers)},
      "triggers" => [%{"type" => "schedule", "settings" => Questions.schedule(answers)}],
      "groups" => [
        %{"key" => "ask", "name" => gettext("Read the advisories"), "x" => 0, "y" => 0},
        %{"key" => "look", "name" => gettext("Look for open work"), "x" => 360, "y" => 0},
        %{"key" => "fix", "name" => gettext("Fix the packages"), "x" => 720, "y" => 0},
        %{"key" => "propose", "name" => gettext("Open the pull request"), "x" => 1080, "y" => 0},
        %{"key" => "well", "name" => gettext("All is well"), "x" => 360, "y" => 300},
        %{"key" => "open", "name" => gettext("It is being fixed"), "x" => 720, "y" => 300},
        %{"key" => "ended", "name" => gettext("Nothing to open"), "x" => 1080, "y" => 300}
      ],
      "steps" => read_steps(answers) ++ last_steps(answers),
      "pipes" => [
        %{"from" => "ask", "to" => "look", "on" => "true", "label" => gettext("Listed")},
        %{"from" => "ask", "to" => "well", "on" => "false", "label" => gettext("Nothing")},
        %{"from" => "look", "to" => "fix", "on" => "none", "label" => gettext("Nothing")},
        %{"from" => "look", "to" => "open", "on" => "found", "label" => gettext("Found")},
        %{"from" => "fix", "to" => "propose"},
        %{"from" => "fix", "to" => "ended", "on" => "late", "label" => gettext("Nobody took it")},
        %{
          "from" => "fix",
          "to" => "ended",
          "on" => "failed",
          "label" => gettext("The checks failed")
        },
        %{
          "from" => "fix",
          "to" => "ended",
          "on" => "stopped",
          "label" => gettext("A person stopped it")
        }
      ]
    }
  end

  # The words of its task's title, which a later night finds again while the task is open.
  @title "Update the packages with a known advisory"

  defp read_steps(answers) do
    [
      %{
        "id" => "alerts",
        "group" => "ask",
        "type" => "http",
        "name" => gettext("Read the advisories"),
        "settings" =>
          GitHub.call(
            answers,
            "GET",
            "/dependabot/alerts?state=open&per_page=100&severity=" <>
              severities(answers.severity)
          )
      },
      %{
        "id" => "listed",
        "group" => "ask",
        "type" => "data.transform",
        "name" => gettext("Write them one a line"),
        "settings" => %{
          "set" => %{
            "count" => %{"length" => "steps.alerts.output.body"},
            "lines" => %{
              "join" => "steps.alerts.output.body",
              "as" =>
                "{{dependency.package.name}} in {{dependency.manifest_path}}: {{security_advisory.summary}} ({{security_advisory.ghsa_id}}), fixed in {{security_vulnerability.first_patched_version.identifier}}",
              "with" => "\n"
            }
          }
        }
      },
      %{
        "id" => "any",
        "group" => "ask",
        "type" => "condition",
        "name" => gettext("Is a package listed?"),
        "settings" => %{
          "rules" => [%{"path" => "steps.listed.output.count", "op" => "gt", "value" => 0}]
        }
      },
      %{
        "id" => "alike",
        "group" => "look",
        "type" => "github.open_work",
        "name" => gettext("Look for open work"),
        "settings" => %{
          "connection" => answers.connection,
          "repository" => answers.repo,
          "title" => @title
        }
      }
    ]
  end

  # GitHub is asked for each one that counts, from the mildest to the worst.
  defp severities(mildest) do
    ~w(low medium high critical)
    |> Enum.drop_while(&(&1 != mildest))
    |> Enum.join(",")
  end

  defp last_steps(answers) do
    [
      %{
        "id" => "task",
        "group" => "fix",
        "type" => "agent.session",
        "name" => gettext("Fix the packages"),
        "settings" => %{
          "connection" => answers.connection,
          "repository" => answers.repo,
          "task" =>
            @title <>
              ". The value advisories lists them, one a line. Update each package to a version its advisory calls fixed, with the smallest change, and run the tests. " <>
              GitHub.pull_request_text(),
          "input" => [%{"name" => "advisories", "value" => "{{steps.listed.output.lines}}"}]
        }
      },
      %{
        "id" => "pull",
        "group" => "propose",
        "type" => "github.pull_request",
        "name" => gettext("Open the pull request"),
        "settings" => %{
          "connection" => answers.connection,
          "repository" => answers.repo,
          "task" => "{{steps.task.output.task_id}}",
          "branch" => "{{steps.task.output.branch}}",
          "tree" => "{{steps.task.output.tree}}",
          "title" => @title,
          "body" =>
            "{{steps.task.output.answer}}\n\n{{steps.listed.output.lines}}\n\n{{steps.task.output.evidence.text}}",
          "draft" => true
        }
      },
      %{
        "id" => "say_well",
        "group" => "well",
        "type" => "flow.log",
        "name" => gettext("Say all is well"),
        "settings" => %{
          "level" => "info",
          "message" => gettext("No advisory is open for a package of the repository.")
        }
      },
      %{
        "id" => "say_open",
        "group" => "open",
        "type" => "flow.log",
        "name" => gettext("Say it is being fixed"),
        "settings" => %{
          "level" => "info",
          "message" =>
            gettext("Open work is about them already:") <> " {{steps.alike.output.lines}}"
        }
      },
      %{
        "id" => "say_ended",
        "group" => "ended",
        "type" => "flow.log",
        "name" => gettext("Say why"),
        "settings" => %{
          "level" => "error",
          "message" => gettext("No pull request was opened:") <> " {{steps.task.output.why}}"
        }
      }
    ]
  end
end
