# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.MeetingNotes do
  @moduledoc """
  "Keep meeting notes" (#317): a transcript, or a recording of the media library, comes in by the
  form or a webhook; a model keeps the decisions, the open questions and who does what
  (`ai.extract`), and the note is kept (`knowledge.save`).

    * A file is read by its own step (`MishkaAutomation.StepType.KnowledgeReadFile`): a recording is
      written out by the site's model for voice notes and counts against the budgets here, a PDF or
      a text costs nothing. A site with no such model keeps no note of a recording, and the run says
      where to set one. Given both, a text and a file, the note is made of both.
    * What was said reaches the model only between fences (`MishkaAutomation.AI.Fence`), and no
      step acts outside Knowledge.
    * A note that invents is worse than a short one: the step is told to link two things only when a
      speaker did, and `test/fixtures/meetings` holds meetings where facts stand beside decisions.
    * Nothing given, a file that cannot be read, a refusal and an answer that does not fit keep no
      note, and the run says why.
  """

  use MishkaAutomation.Template,
    key: "meeting_notes",
    label: "Keep meeting notes",
    summary:
      "Send a recording or a transcript. It keeps the decisions, the open questions and who does what.",
    settings: MishkaAutomation.AI.Template.SecondBrain.Keeps,
    group: "Second brain",
    source: "Knowledge",
    icon: "doc",
    tint: :green,
    usual_cost: "one small model call a meeting, and one more to write out a recording",
    needs: [
      %{
        kind: :setup,
        name: "A model key",
        help: "To write the notes. A recording also needs the model for voice notes.",
        check: MishkaAutomation.AI.Template.SecondBrain
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Template.{Parts, SecondBrain}

  @prompt """
  Write the notes of this meeting from what was said in it.

  <<<said
  {{steps.given.output.text}}

  {{steps.file.output.text}}
  said>>>
  """

  @task """
  You keep the notes of a team. Somebody who was not in the meeting must know from them what was \
  settled and what is left to do. \
  Write in the language that was spoken. Use only what was said, and keep names, numbers and dates \
  as they were said. \
  Write each thing on its own, as it was said, and no more. Give a reason only when a speaker gave \
  it as the reason; never join two things yourself. \
  A decision is what the people agreed on, not what one of them proposed. A question that was \
  answered is not open. A task has its person first when one was named, then what they do, then by \
  when if that was said: "Lena: send the price list by Friday". A thing nobody took is not a task \
  of anybody: say "Nobody yet: ...". \
  A list with nothing in it stays empty: never fill it with a guess. "tags" always names two to \
  five subjects. \
  When nothing that was said is worth keeping, answer with an empty summary.\
  """

  @impl true
  def sample_input do
    %{
      "text" =>
        gettext(
          "Lena: The new price list is ready. Oscar: Then we publish it on Monday. Lena: Agreed. Who tells the shops? Oscar: I will, before Friday. Lena: And do we keep the old mugs? Oscar: Let us decide next week."
        )
    }
  end

  @impl true
  def setup_keys(_context) do
    [SecondBrain.reach_key() | Parts.budget_keys()] ++
      [Parts.voice_key(gettext("Such as: Jonas and Priya run the shop, the others help"))]
  end

  @impl true
  def budgets(answers), do: Parts.budgets(answers)

  @impl true
  def draft(answers) do
    info = info()

    %{
      "meta" => %{"name" => info.label, "description" => info.summary},
      "triggers" => [%{"type" => "manual"}],
      "inputs" => %{
        "fields" => [
          %{
            "name" => "text",
            "type" => "text",
            "label" => gettext("What was said"),
            "help" => gettext("Paste the transcript, or what you wrote down.")
          },
          %{
            "name" => "file",
            "type" => "string",
            "format" => "file",
            "label" => gettext("A recording or a file of the meeting"),
            "help" => gettext("A file of the media library, by its id.")
          }
        ]
      },
      "groups" => [
        %{"key" => "take", "name" => gettext("Take what came in"), "x" => 0, "y" => 0},
        %{"key" => "read", "name" => gettext("Read the file"), "x" => 360, "y" => 0},
        %{"key" => "digest", "name" => gettext("Write the notes"), "x" => 720, "y" => 0},
        %{"key" => "save", "name" => gettext("Keep them"), "x" => 1080, "y" => 0},
        %{"key" => "empty", "name" => gettext("Nothing to read"), "x" => 360, "y" => 300},
        %{"key" => "nothing", "name" => gettext("No note"), "x" => 1080, "y" => 300}
      ],
      "steps" => steps(answers),
      "pipes" => [
        SecondBrain.holds("take", "read", "input.file", gettext("A file came in")),
        SecondBrain.holds("take", "digest", "steps.given.output.text", gettext("A text came in")),
        %{"from" => "take", "to" => "empty", "label" => gettext("Neither")},
        %{"from" => "read", "to" => "digest"},
        SecondBrain.leaves("read", "empty", "error", gettext("It could not be read")),
        %{"from" => "digest", "to" => "save"},
        SecondBrain.leaves("digest", "nothing", "refused", gettext("The model refused")),
        SecondBrain.leaves("digest", "nothing", "invalid", gettext("Its answer did not fit"))
      ]
    }
  end

  defp steps(answers) do
    [
      %{
        "id" => "given",
        "group" => "take",
        "type" => "data.transform",
        "name" => gettext("Take the text"),
        "settings" => %{"set" => %{"text" => "{{input.text}}"}}
      },
      %{
        "id" => "file",
        "group" => "read",
        "type" => "knowledge.read_file",
        "name" => gettext("Read the recording or the file"),
        "settings" => %{"file" => "{{input.file}}"}
      },
      %{
        "id" => "facts",
        "group" => "digest",
        "type" => "ai.extract",
        "name" => gettext("Find what was decided"),
        "settings" => %{
          "job" => "fast_cheap",
          "instructions" => Parts.instructions(@task, answers),
          "prompt" => @prompt,
          "max_tokens" => 12_000,
          "fields" => [
            %{
              "name" => "title",
              "help" =>
                "The subjects of the meeting in one line, so it is found in a list of many: \"New price list and the old mugs\", never \"Meeting notes\".",
              "most" => 200
            },
            %{
              "name" => "summary",
              "help" =>
                "Two to four plain sentences: what it was about and how it ended. What happened and what was decided stand in sentences of their own.",
              "most" => 1000
            },
            %{
              "name" => "decisions",
              "kind" => "list",
              "help" =>
                "What was agreed, one short sentence each, in the words that were used and without what led to it."
            },
            %{
              "name" => "questions",
              "kind" => "list",
              "help" =>
                "What was asked and left open, each written as a question that ends with a question mark."
            },
            %{
              "name" => "tasks",
              "kind" => "list",
              "help" => "Who does what, by when: the person first, one sentence each."
            },
            %{
              "name" => "tags",
              "kind" => "list",
              "help" =>
                "Two to five subjects, one or two words each, in small letters. No word like meeting or notes."
            }
          ]
        }
      },
      %{
        "id" => "lines",
        "group" => "save",
        "type" => "data.transform",
        "name" => gettext("Lay out the notes"),
        "settings" => %{
          "set" => %{
            "decisions" => %{
              "list" => "steps.facts.output.decisions",
              "title" => gettext("Decisions")
            },
            "questions" => %{
              "list" => "steps.facts.output.questions",
              "title" => gettext("Open questions")
            },
            "tasks" => %{
              "list" => "steps.facts.output.tasks",
              "title" => gettext("Who does what")
            }
          }
        }
      },
      SecondBrain.keep(
        "save",
        answers,
        "{{steps.facts.output.summary}}\n\n{{steps.lines.output.decisions}}\n\n{{steps.lines.output.questions}}\n\n{{steps.lines.output.tasks}}",
        "{{steps.file.output.source}}"
      ),
      SecondBrain.say(
        "no_words",
        "empty",
        gettext("Say there is nothing to read"),
        gettext("No note was kept. Send a text or a file of the meeting that can be read.") <>
          " {{steps.file.output.error}}"
      ),
      SecondBrain.say(
        "no_note",
        "nothing",
        gettext("Say why there is no note"),
        gettext("No note was kept:") <>
          " {{steps.facts.output.why}}{{steps.facts.output.errors}}"
      )
    ]
  end
end
