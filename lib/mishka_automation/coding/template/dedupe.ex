# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Template.Dedupe do
  @moduledoc """
  "De-duplicate first" (#40): when an issue is opened on a GitHub repository, it looks for an open
  issue, pull request or coding task about the same thing
  (`MishkaAutomation.Coding.Hosts.GitHub.OpenWork`) and tells a person which, before anyone builds it
  twice. It writes nothing on GitHub.

    * Every event of the webhook comes here; one that opens no issue ends on a log line.
    * The title is what anyone may have written. It is only compared, by its words: no model reads it.
    * An issue nothing is like ends on a log line, and nobody is told.
  """

  alias MishkaAutomation.Template.GitHub

  defmodule Asks do
    @moduledoc "Its questions: the repository, its connection and who is told."
    use GuardedStruct,
      fragments: [
        MishkaAutomation.Template.GitHub.Asks,
        MishkaAutomation.Template.Asks.Approver
      ]

    guardedstruct authorized_fields: true do
    end
  end

  use MishkaAutomation.Template,
    key: "dedupe",
    label: "De-duplicate first",
    summary: "Looks for an open task or pull request before anyone builds it twice.",
    settings: Asks,
    group: "Engineering",
    source: "Engineering",
    icon: "copy",
    tint: :peach,
    usual_cost: "no model cost",
    needs: [
      %{
        kind: :connection,
        name: "GitHub",
        help: "To read what is open: a token that may read Issues and Pull requests",
        connection_kind: "github"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Questions

  @impl true
  def sample_input(answers),
    do:
      GitHub.sample(answers, %{
        "action" => "opened",
        "issue" => %{"number" => 12, "title" => "The cart loses its lines on a reload"}
      })

  @impl true
  def setup_keys(context) do
    [
      GitHub.repo_key(),
      Questions.approver_key(context) |> Keyword.put(:label, gettext("Who is told?")),
      GitHub.connection_key(context, ["github"])
    ]
  end

  @impl true
  def describe(answers) do
    gettext(
      "When an issue is opened on {$repo}, it looks for open work about the same thing and tells a person.",
      repo: answers.repo
    )
  end

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label, "description" => describe(answers)},
      "triggers" => [GitHub.trigger()],
      "groups" => [
        %{"key" => "opened", "name" => gettext("Is it a new issue?"), "x" => 0, "y" => 0},
        %{"key" => "look", "name" => gettext("Look for open work"), "x" => 360, "y" => 0},
        %{"key" => "notify", "name" => gettext("Tell a person"), "x" => 720, "y" => 0},
        %{"key" => "other", "name" => gettext("Something else"), "x" => 360, "y" => 300},
        %{"key" => "new", "name" => gettext("Nothing is like it"), "x" => 720, "y" => 300}
      ],
      "steps" => steps(answers),
      "pipes" => [
        %{"from" => "opened", "to" => "look", "on" => "true", "label" => gettext("Yes")},
        %{"from" => "opened", "to" => "other", "on" => "false", "label" => gettext("No")},
        %{"from" => "look", "to" => "notify", "on" => "found", "label" => gettext("Found")},
        %{"from" => "look", "to" => "new", "on" => "none", "label" => gettext("Nothing")}
      ]
    }
  end

  defp steps(answers) do
    [
      %{
        "id" => "is_new",
        "group" => "opened",
        "type" => "condition",
        "name" => gettext("Was an issue opened?"),
        "settings" => %{
          "rules" => [
            %{"path" => "input.action", "op" => "one_of", "value" => ["opened", "reopened"]},
            %{"path" => "input.issue.title", "op" => "not_empty"}
          ]
        }
      },
      %{
        "id" => "not_new",
        "group" => "other",
        "type" => "flow.log",
        "name" => gettext("Say there is nothing to look for"),
        "settings" => %{
          "level" => "info",
          "message" => gettext("This event of the repository opens no issue.")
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
          "title" => "{{input.issue.title}}",
          "issue" => "{{input.issue.number}}"
        }
      },
      %{
        "id" => "tell",
        "group" => "notify",
        "type" => "cms.notify",
        "name" => gettext("Tell a person"),
        "settings" => %{
          "to" => [answers.approver],
          "title" => gettext("There is open work like a new issue of") <> " " <> answers.repo,
          "text" =>
            "\#{{input.issue.number}}: {{input.issue.title}}\n\n{{steps.alike.output.lines}}"
        }
      },
      %{
        "id" => "say_new",
        "group" => "new",
        "type" => "flow.log",
        "name" => gettext("Say nothing is like it"),
        "settings" => %{
          "level" => "info",
          "message" =>
            gettext("Nothing open is about the same thing as the issue") <>
              " \#{{input.issue.number}}"
        }
      }
    ]
  end
end
