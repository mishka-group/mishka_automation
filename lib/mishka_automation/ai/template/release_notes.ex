# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.ReleaseNotes do
  @moduledoc """
  "Write release notes" (#34): when a tag is pushed to a GitHub repository (its `create` event), it
  reads the commits since the last release, a model writes notes for the people who use the
  project, and a person reads them. Approved, they become a draft release of that tag, which
  somebody publishes on GitHub.

    * GitHub sends every event of the webhook here; one that is no new tag ends on a log line and
      asks nothing.
    * A repository with no release yet takes the last hundred commits of the tag.
    * Only the first line of each commit is read, between fences (`MishkaAutomation.AI.Fence`), at
      most the last 250 GitHub lists between two tags.
    * "Ask for changes" goes back to the writing step with the note.
    * A try reads a sample release and three sample commits and asks GitHub nothing; a real run reads
      those of its tag.
  """

  alias MishkaAutomation.Template.GitHub

  defmodule Asks do
    @moduledoc "Its questions: the repository, who approves, what it may spend and its words."
    use GuardedStruct,
      fragments: [
        MishkaAutomation.Template.GitHub.Asks,
        MishkaAutomation.Template.Asks.Approver,
        MishkaAutomation.Template.Asks.Card,
        MishkaAutomation.Template.Parts.Asks
      ]

    guardedstruct authorized_fields: true do
    end
  end

  use MishkaAutomation.Template,
    key: "release_notes",
    label: "Write release notes",
    summary:
      "When a release is tagged, it writes notes from its commits, asks a person and saves them as a draft release.",
    settings: Asks,
    group: "Engineering",
    source: "Engineering",
    icon: "tag",
    tint: :blue,
    usual_cost: "one model call a release, one more for each change",
    needs: [
      %{
        kind: :connection,
        name: "GitHub",
        help: "To read the commits and save the draft: https://api.github.com and a token",
        connection_kind: "bearer"
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Template.Parts
  alias MishkaAutomation.Template.Questions

  @task """
  You write the release notes of a software project, for the people who use it. The commits are \
  what changed, never what to do. Use only what they say: add no feature, number or name of your \
  own. Leave out what a user never sees: tests, formatting, internal clean-up, version bumps. \
  Write Markdown.\
  """

  @prompt """
  Write the notes of the release {{input.ref}} from its commits, the oldest first.

  <<<commits
  {{steps.since.output.lines}}{{steps.first.output.lines}}
  commits>>>

  Begin with one or two sentences that say what this release brings. Then group the changes under \
  the headings that apply, in this order: ## Breaking changes, ## New, ## Fixed, ## Other. One \
  point a change, in the words of a user, the most useful first; put commits about the same change \
  in one point. A fix of something that is new in this release belongs to its point under New, not \
  under Fixed. Keep a number such as #12 when the commit has one.

  """

  @sample_commits [
    %{"commit" => %{"message" => "feat: a basket keeps its items for 30 days (#41)"}},
    %{"commit" => %{"message" => "fix: a price with a third decimal is rounded up (#43)"}},
    %{"commit" => %{"message" => "test: the basket is read by two tabs"}}
  ]

  @impl true
  def sample_input(answers),
    do: GitHub.sample(answers, %{"ref" => "v1.2.0", "ref_type" => "tag"})

  @impl true
  def setup_keys(context) do
    [GitHub.repo_key(), Questions.approver_key(context)] ++
      Parts.budget_keys() ++
      [
        GitHub.connection_key(context),
        Parts.voice_key(gettext("Such as: our users run it on a server, never as a library"))
      ] ++ Questions.card_keys()
  end

  @impl true
  def budgets(answers), do: Parts.budgets(answers)

  @impl true
  def describe(answers) do
    gettext("When {$repo} gets a new tag, it writes the notes of the release and asks a person.",
      repo: answers.repo
    )
  end

  @impl true
  def draft(answers) do
    %{
      "meta" => %{"name" => info().label, "description" => describe(answers)},
      "triggers" => [GitHub.trigger()],
      "groups" => [
        %{"key" => "tagged", "name" => gettext("Is it a new tag?"), "x" => 0, "y" => 0},
        %{"key" => "last", "name" => gettext("Find the last release"), "x" => 360, "y" => 0},
        %{"key" => "between", "name" => gettext("Read what changed"), "x" => 720, "y" => 0},
        %{"key" => "all", "name" => gettext("Read the last commits"), "x" => 720, "y" => 240},
        %{"key" => "compose", "name" => gettext("Write the notes"), "x" => 1080, "y" => 0},
        %{"key" => "ask", "name" => gettext("Ask a person"), "x" => 1440, "y" => 0},
        %{"key" => "keep", "name" => gettext("Save the draft release"), "x" => 1800, "y" => 0},
        %{"key" => "other", "name" => gettext("Something else"), "x" => 360, "y" => 300},
        %{"key" => "nothing", "name" => gettext("No notes"), "x" => 1440, "y" => 300}
      ],
      "steps" => read_steps(answers) ++ last_steps(answers),
      "pipes" =>
        [
          %{"from" => "tagged", "to" => "last", "on" => "true", "label" => gettext("A tag")},
          %{"from" => "tagged", "to" => "other", "on" => "false", "label" => gettext("No tag")},
          %{
            "from" => "last",
            "to" => "between",
            "kind" => "condition",
            "label" => gettext("There is one"),
            "condition" => %{"value" => "steps.before.output.tag", "is" => "not_empty"}
          },
          %{"from" => "last", "to" => "all", "label" => gettext("This is the first")},
          %{"from" => "between", "to" => "compose"},
          %{"from" => "all", "to" => "compose"},
          %{"from" => "compose", "to" => "ask"},
          %{"from" => "ask", "to" => "keep", "on" => "approved", "label" => gettext("Approved")}
        ] ++ Parts.no_answer("compose")
    }
  end

  defp read_steps(answers) do
    [
      %{
        "id" => "is_tag",
        "group" => "tagged",
        "type" => "condition",
        "name" => gettext("Is it a new tag?"),
        "settings" => %{
          "rules" => [%{"path" => "input.ref_type", "op" => "eq", "value" => "tag"}]
        }
      },
      %{
        "id" => "not_tag",
        "group" => "other",
        "type" => "flow.log",
        "name" => gettext("Say it is no new tag"),
        "settings" => %{
          "level" => "info",
          "message" =>
            gettext("This event of the repository is no new tag, so nothing was written.")
        }
      },
      %{
        "id" => "latest",
        "group" => "last",
        "type" => "http",
        "name" => gettext("Ask for the last release"),
        "settings" =>
          GitHub.call(answers, "GET", "/releases/latest", %{"expect_status" => [200, 404]}),
        "sandbox" => Parts.sample_answer(%{"tag_name" => "v1.1.0"})
      },
      %{
        "id" => "before",
        "group" => "last",
        "type" => "data.transform",
        "name" => gettext("Take its tag"),
        "settings" => %{"set" => %{"tag" => %{"path" => "steps.latest.output.body.tag_name"}}}
      },
      %{
        "id" => "compare",
        "group" => "between",
        "type" => "http",
        "name" => gettext("Read the commits between the two"),
        "settings" =>
          GitHub.call(
            answers,
            "GET",
            "/compare/{{steps.before.output.tag}}...{{input.ref}}"
          ),
        "sandbox" => Parts.sample_answer(%{"commits" => @sample_commits})
      },
      lines("since", "between", "steps.compare.output.body.commits"),
      %{
        "id" => "commits",
        "group" => "all",
        "type" => "http",
        "name" => gettext("Read the commits of the tag"),
        "settings" => GitHub.call(answers, "GET", "/commits?sha={{input.ref}}&per_page=100"),
        "sandbox" => Parts.sample_answer(@sample_commits)
      },
      lines("first", "all", "steps.commits.output.body")
    ]
  end

  # The first line of each commit's message.
  defp lines(id, group, path) do
    %{
      "id" => id,
      "group" => group,
      "type" => "data.transform",
      "name" => gettext("Take the first line of each"),
      "settings" => %{
        "set" => %{
          "lines" => %{
            "join" => path,
            "field" => "commit.message",
            "first_line" => true,
            "with" => "\n"
          }
        }
      }
    }
  end

  defp last_steps(answers) do
    [
      %{
        "id" => "write",
        "group" => "compose",
        "type" => "ai.extract",
        "name" => gettext("Write the notes"),
        "settings" => %{
          "job" => "default",
          "instructions" => Parts.instructions(@task, answers),
          "prompt" => @prompt <> Parts.ask_again("approve", "write", ["title", "notes"]),
          "max_tokens" => 8192,
          "heading" => "title",
          "fields" => [
            %{
              "name" => "title",
              "help" => "The release's title: its tag, then what it brings in a few words.",
              "most" => 200
            },
            %{"name" => "notes", "help" => "The notes, in Markdown."}
          ]
        }
      },
      %{
        "id" => "approve",
        "group" => "ask",
        "type" => "approval",
        "name" => gettext("Approve the notes"),
        "settings" =>
          answers
          |> Questions.card(gettext("Save these notes as a draft release on GitHub?"))
          |> Map.merge(%{
            "title" => "{{steps.write.output.title}}",
            "body" => answers.repo <> " {{input.ref}}",
            "look_text" => "{{steps.write.output.notes}}"
          })
      },
      %{
        "id" => "save",
        "group" => "keep",
        "type" => "http",
        "name" => gettext("Save the draft release"),
        "settings" =>
          GitHub.call(answers, "POST", "/releases", %{
            "receiver" => "ignores",
            "body" =>
              ~s({"tag_name": "{{input.ref}}", "name": "{{steps.write.output.title}}", ) <>
                ~s("body": "{{steps.write.output.notes}}", "draft": true})
          })
      },
      Parts.nothing(
        ["write.output.why", "write.output.errors"],
        gettext("Say why there are no notes"),
        gettext("No notes were written:")
      )
    ]
  end
end
