# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Template.AskNotes do
  @moduledoc """
  "Ask your notes" (#317): a question comes in by the form or a webhook; it finds the notes that may
  answer it (`knowledge.search`) and has a model answer from them, each sentence with its source
  (`ai.answer`, `MishkaAutomation.AI.StepType.Answer`). The answer with its sources is the last
  step's output, which the run's page shows.

    * It reads the notes the run may read, or those of the one memory its setup names; never a
      personal note, and never one the person who started it may not see
      (`MishkaAutomation.Knowledge.RunReaders`).
    * With no note found no model is asked. With none that answers, the run says "The notes do not
      answer this." and makes nothing up.
    * Its answer is for a person and weighs several notes, so it takes the job `default`, as every
      template that writes for a person does; the two that only take facts out of one text take
      `fast_cheap`.
    * A memory more is picked in the Builder, in "Memories it reads" of its search step.
  """

  defmodule Asks do
    @moduledoc "Its questions: which memory it reads, and what it may spend."
    use GuardedStruct
    use Gettext, backend: MishkaCmsCore.Gettext

    guardedstruct authorized_fields: true do
      field :memory, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=36])",
        validator: {__MODULE__, :memory}

      field :budget, integer(), default: 10, derives: "validate(integer, min_len=1, max_len=500)"

      field :day_limit, integer(),
        default: 2,
        derives: "validate(integer, min_len=1, max_len=500)"
    end

    @doc false
    def memory(name, value) when value in [nil, ""], do: {:ok, name, nil}

    def memory(name, value) do
      case Ecto.UUID.cast(value) do
        {:ok, id} -> {:ok, name, id}
        :error -> {:error, name, gettext("Pick one of the memories.")}
      end
    end
  end

  use MishkaAutomation.Template,
    key: "ask_notes",
    label: "Ask your notes",
    summary: "Ask a question. It answers from the notes you may read, with the sources.",
    settings: Asks,
    group: "Second brain",
    source: "Knowledge",
    icon: "search",
    tint: :lavender,
    usual_cost: "one model call a question, none when no note is found"

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Template.SecondBrain
  alias MishkaAutomation.Builder.KnowledgeSetup
  alias MishkaAutomation.Template.Parts

  @impl true
  def sample_input, do: %{"question" => gettext("How long does a refund take?")}

  @impl true
  def setup_keys(context) do
    [
      [
        name: :memory,
        type: :select,
        mode: :search,
        span: 2,
        options: [
          {gettext("Every memory it may read"), ""} | KnowledgeSetup.choices(context)
        ],
        label: gettext("Which notes does it answer from?")
      ]
      | Parts.budget_keys()
    ]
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
            "name" => "question",
            "type" => "string",
            "label" => gettext("The question"),
            "help" => gettext("How long does a refund take?"),
            "required" => true,
            "max" => 500
          }
        ]
      },
      "groups" => [
        %{"key" => "look", "name" => gettext("Find the notes"), "x" => 0, "y" => 0},
        %{"key" => "reply", "name" => gettext("Answer from them"), "x" => 360, "y" => 0},
        %{"key" => "none", "name" => gettext("No answer"), "x" => 360, "y" => 300},
        %{"key" => "refused", "name" => gettext("The model refused"), "x" => 720, "y" => 300}
      ],
      "steps" => steps(answers),
      "pipes" => [
        %{
          "from" => "look",
          "to" => "reply",
          "on" => "found",
          "label" => gettext("It found notes")
        },
        SecondBrain.leaves("look", "none", "nothing", gettext("It found none")),
        SecondBrain.leaves("reply", "none", "no_answer", gettext("None answers it")),
        SecondBrain.leaves("reply", "refused", "refused", gettext("The model refused"))
      ]
    }
  end

  defp steps(answers) do
    [
      %{
        "id" => "find",
        "group" => "look",
        "type" => "knowledge.search",
        "name" => gettext("Find notes"),
        "settings" => %{
          "query" => "{{input.question}}",
          "limit" => 8,
          "memory_ids" => List.wrap(answers.memory)
        }
      },
      %{
        "id" => "answer",
        "group" => "reply",
        "type" => "ai.answer",
        "name" => gettext("Answer from the notes"),
        "settings" => %{
          "job" => "default",
          "question" => "{{input.question}}",
          "sources" => "{{steps.find.output.hits}}",
          "max_tokens" => 1024
        }
      },
      SecondBrain.say(
        "no_answer",
        "none",
        gettext("Say the notes do not answer it"),
        gettext("The notes do not answer this.")
      ),
      SecondBrain.say(
        "no_words",
        "refused",
        gettext("Say the model refused"),
        gettext("The model refused to answer:") <> " {{steps.answer.output.why}}"
      )
    ]
  end
end
