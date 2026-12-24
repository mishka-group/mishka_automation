# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Template.CveWatch do
  @moduledoc """
  "CVE watch" (#40): on its schedule it reads the advisories GitHub matched to the lock files of a
  repository (its Dependabot alerts), and gives a coding agent the task to fix the packages, unless an
  open task or pull request is about that already (`MishkaAutomation.Coding.Hosts.GitHub.OpenWork`).

  A night with no advisory ends on a log line. The advisories reach the agent as values of its task, not
  as its words.

  Its last step is a coding agent that works on a repository, which no step can do yet, so it waits
  (`waits/0`): its card is pale and nobody can use it.
  """

  alias MishkaAutomation.AI.Template.GitHub

  defmodule Asks do
    @moduledoc "Its questions: the repository, how bad an advisory must be and when it looks."
    use GuardedStruct,
      fragments: [
        MishkaAutomation.AI.Template.GitHub.Asks,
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
        help: "To read the advisories: a token that may read Dependabot alerts and Issues",
        connection_kind: "github"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @impl true
  def waits, do: gettext("It waits for a coding step that works on a repository.")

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
      GitHub.connection_key(context)
    ] ++ Questions.schedule_keys()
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
        %{"key" => "well", "name" => gettext("All is well"), "x" => 360, "y" => 300},
        %{"key" => "open", "name" => gettext("It is being fixed"), "x" => 720, "y" => 300}
      ],
      "steps" => read_steps(answers) ++ last_steps(),
      "pipes" => [
        %{"from" => "ask", "to" => "look", "on" => "true", "label" => gettext("Listed")},
        %{"from" => "ask", "to" => "well", "on" => "false", "label" => gettext("Nothing")},
        %{"from" => "look", "to" => "fix", "on" => "none", "label" => gettext("Nothing")},
        %{"from" => "look", "to" => "open", "on" => "found", "label" => gettext("Found")}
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

  defp last_steps do
    [
      %{
        "id" => "task",
        "group" => "fix",
        "type" => "agent.session",
        "name" => gettext("Fix the packages"),
        "settings" => %{
          "task" =>
            @title <>
              ". The value advisories lists them, one a line. Update each package to a version its advisory calls fixed, with the smallest change, and run the tests.",
          "input" => [%{"name" => "advisories", "value" => "{{steps.listed.output.lines}}"}]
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
      }
    ]
  end
end
