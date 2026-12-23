# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.SaveArticle do
  @moduledoc """
  "Save an article to the second brain" (#317): the address of a page comes in, by the form or a
  webhook; it gets the page, has a model write the note's title, summary, points and tags
  (`ai.extract`), and keeps the note with its link (`knowledge.save`). The summary and the tags are
  handed to that step as they are, so nothing is summarized twice.

    * The page reaches the model only between fences (`MishkaAutomation.AI.Fence`), and no step
      acts outside Knowledge, so a page that tells the model what to do can at most make a bad
      note, which a person reads and marks old.
    * The address is checked when the page is read (`MishkaAutomation.StepType.Net`): one inside
      this network is refused.
    * A page that is not reached, one with no words, a refusal and an answer that does not fit keep
      no note, and the run says why. The model is told to leave the summary empty when the page
      holds nothing to keep (a sign-in wall, an error page), which is an answer that does not fit.
  """

  use MishkaAutomation.Template,
    key: "save_article",
    label: "Save an article to the second brain",
    summary: "Share a link. It keeps a summary, tags and the source for later runs.",
    settings: MishkaAutomation.AI.Template.SecondBrain.Keeps,
    group: "Second brain",
    source: "Knowledge",
    icon: "data",
    tint: :green,
    usual_cost: "one small model call a link",
    needs: [
      %{
        kind: :setup,
        name: "A model key",
        help: "To write the summary and the tags",
        check: MishkaAutomation.AI.Template.SecondBrain
      }
    ]

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Template.{Parts, SecondBrain}

  @prompt """
  Read this web page and write a note of it.

  <<<page
  Address: {{input.url}}

  {{steps.page.output.words}}
  page>>>
  """

  @task """
  You keep the notes of a team. Somebody who never saw the page must be able to use your note \
  months from now, so write what the page says, not that it says it: never begin with "The page" or \
  "This article", and name who its "we" and "you" are, such as the shop and its customers. \
  Write in the language of the page. Use only what the page says: add no fact, number, name or \
  judgement of your own. Keep its names, numbers, prices and dates exactly as they stand there. \
  Leave out menus, cookie notices, advertising and calls to subscribe. \
  Fill every part of the note: the summary is a few sentences and no list, the facts stand in \
  "points" and only there, and "tags" always names two to five subjects. \
  When the page holds nothing to keep, such as a sign-in form or an error, answer with an empty \
  summary.\
  """

  @impl true
  def sample_input, do: %{"url" => "https://example.com/"}

  @impl true
  def setup_keys(_context) do
    [SecondBrain.reach_key() | Parts.budget_keys()] ++
      [Parts.voice_key(gettext("Such as: we sell lamps, so note what it says about light"))]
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
            "name" => "url",
            "type" => "string",
            "format" => "url",
            "label" => gettext("The address of the page"),
            "help" => "https://…",
            "required" => true
          }
        ]
      },
      "groups" => [
        %{"key" => "get", "name" => gettext("Get the page"), "x" => 0, "y" => 0},
        %{"key" => "read", "name" => gettext("Read the page"), "x" => 360, "y" => 0},
        %{"key" => "digest", "name" => gettext("Write the note"), "x" => 720, "y" => 0},
        %{"key" => "save", "name" => gettext("Keep it"), "x" => 1080, "y" => 0},
        %{"key" => "empty", "name" => gettext("Nothing to read"), "x" => 360, "y" => 300},
        %{"key" => "nothing", "name" => gettext("No note"), "x" => 1080, "y" => 300}
      ],
      "steps" => steps(answers),
      "pipes" => [
        %{"from" => "get", "to" => "read"},
        SecondBrain.leaves("get", "empty", "error", gettext("It was not reached")),
        SecondBrain.holds("read", "digest", "steps.page.output.words", gettext("It has words")),
        %{"from" => "read", "to" => "empty", "label" => gettext("It has none")},
        %{"from" => "digest", "to" => "save"},
        SecondBrain.leaves("digest", "nothing", "refused", gettext("The model refused")),
        SecondBrain.leaves("digest", "nothing", "invalid", gettext("Its answer did not fit"))
      ]
    }
  end

  defp steps(answers) do
    [
      %{
        "id" => "fetch",
        "group" => "get",
        "type" => "http",
        "name" => gettext("Get the page"),
        "settings" => %{"method" => "GET", "url" => "{{input.url}}", "timeout_ms" => 20_000},
        "sandbox" => Parts.sample_page()
      },
      %{
        "id" => "page",
        "group" => "read",
        "type" => "data.transform",
        "name" => gettext("Keep its words"),
        "settings" => %{
          "set" => %{"words" => %{"words" => "steps.fetch.output.body", "most" => 40_000}}
        }
      },
      %{
        "id" => "facts",
        "group" => "digest",
        "type" => "ai.extract",
        "name" => gettext("Write the summary and the tags"),
        "settings" => %{
          "job" => "fast_cheap",
          "instructions" => Parts.instructions(@task, answers),
          "prompt" => @prompt,
          "max_tokens" => 2048,
          "fields" => [
            %{
              "name" => "title",
              "help" =>
                "One line that says what it is about, so it is found in a list. Without the site's name.",
              "most" => 200
            },
            %{
              "name" => "summary",
              "help" =>
                "Two to four plain sentences, no list and no heading: what it says, for whom, and what follows from it.",
              "most" => 1000
            },
            %{
              "name" => "points",
              "kind" => "list",
              "help" =>
                "Three to eight facts one would look up again: figures, names, dates, steps, conditions. One short sentence each. Nothing the summary says already."
            },
            %{
              "name" => "tags",
              "kind" => "list",
              "help" =>
                "Two to five subjects, one or two words each, in small letters. No word like article or news."
            }
          ]
        }
      },
      %{
        "id" => "lines",
        "group" => "save",
        "type" => "data.transform",
        "name" => gettext("List its points"),
        "settings" => %{"set" => %{"points" => %{"list" => "steps.facts.output.points"}}}
      },
      SecondBrain.keep(
        "save",
        answers,
        "{{steps.facts.output.summary}}\n\n{{steps.lines.output.points}}",
        "{{input.url}}"
      ),
      SecondBrain.say(
        "no_words",
        "empty",
        gettext("Say there is nothing to read"),
        gettext("No note was kept. The page was not reached, or it has no text to read:") <>
          " {{input.url}} {{steps.fetch.output.error}}"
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
