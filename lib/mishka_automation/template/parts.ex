# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Parts do
  @moduledoc """
  What the templates with an AI step share (#34), so each asks it the same way:

    * its answers, the fragment `MishkaAutomation.Template.Parts.Asks` (what it may spend a
      month and a day, and what the model keeps in mind), their keys (`budget_keys/0`,
      `voice_key/1`) and the caps they give the workflow (`budgets/1`);
    * the end of a run whose model gave nothing: `no_answer/1`, the pipes from an AI step's group
      on `refused` and `invalid` to the group "nothing", `turned_down/1`, the same for a tool a
      person said no to, and `nothing/3`, that group's log line with why. A pipe follows its group's last step only, so each AI step is the last of its own group;
    * `sample_page/0`, the answer the sandbox gives for the step that gets a web page, so a try goes the
      whole way without the page;
    * `ask_again/3`, the end of a prompt whose answer a person may send back with a note: the note and
      the last answer, between fences (`MishkaAutomation.AI.Fence`).
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  defmodule Asks do
    @moduledoc "What a template with an AI step may spend, and what its model keeps in mind."
    use Spark.Dsl.Fragment, of: GuardedStruct
    import GuardedStruct, only: [guardedstruct: 2]

    guardedstruct authorized_fields: true do
      field :budget, integer(), default: 10, derives: "validate(integer, min_len=1, max_len=500)"

      field :day_limit, integer(),
        default: 2,
        derives: "validate(integer, min_len=1, max_len=500)"

      field :voice, String.t(),
        derives: "sanitize(trim) validate(optional=[string, max_len=2000])"
    end
  end

  @doc "The keys of what it may spend, a month and a day."
  @spec budget_keys() :: [keyword()]
  def budget_keys do
    [
      [
        name: :budget,
        type: :number,
        label: gettext("How much may it spend each month? (US dollars)"),
        required: true
      ],
      [
        name: :day_limit,
        type: :number,
        label: gettext("And at most each day? (US dollars)"),
        required: true
      ]
    ]
  end

  @doc "The key of what the model keeps in mind, under \"More options\", with `example` as its hint."
  @spec voice_key(String.t()) :: keyword()
  def voice_key(example) do
    [
      name: :voice,
      type: :textarea,
      label: gettext("What should it keep in mind?"),
      placeholder: example,
      more: true
    ]
  end

  @doc "The workflow's own caps from the built answers (`c:MishkaAutomation.Template.budgets/1`)."
  @spec budgets(map()) :: [map()]
  def budgets(answers) do
    [
      %{period: :month, cap: answers.budget},
      %{period: :day, cap: answers.day_limit}
    ]
  end

  @doc """
  The choice "Answer with a sample" of a step that gets a web page (`"sandbox"` of an `http` step):
  a try asks no site for it, and the steps after it have words to read. A person sees and changes
  it on the step in the Builder.
  """
  @spec sample_page() :: map()
  def sample_page do
    title = gettext("A sample page")

    words =
      gettext("The sandbox answers with this page. A real run reads the one at the address.")

    sample_answer(
      "<html><head><title>#{title}</title></head><body><h1>#{title}</h1><p>#{words}</p></body></html>"
    )
  end

  @doc """
  The same choice for a step that asks a service: `body`, as an `http` step hands it on, a text or
  what its JSON holds.
  """
  @spec sample_answer(String.t() | map() | [map()]) :: map()
  def sample_answer(body),
    do: %{
      "mode" => "answer",
      "outcome" => "ok",
      "output" => %{"status" => 200, "body" => body}
    }

  @doc "The step's standing words, with what the person asked it to keep in mind after them."
  @spec instructions(String.t(), map()) :: String.t()
  def instructions(task, %{voice: voice}) when voice in [nil, ""], do: task
  def instructions(task, %{voice: voice}), do: task <> "\n\n" <> voice

  @doc "The pipes of the group `from`, whose last step is an AI step, to the group \"nothing\"."
  @spec no_answer(String.t(), [String.t()]) :: [map()]
  def no_answer(from, outcomes \\ ["refused", "invalid"]) do
    for outcome <- outcomes,
        do: %{"from" => from, "to" => "nothing", "on" => outcome, "label" => why(outcome)}
  end

  @doc "The pipe of the group `from`, whose last step uses a tool, once a person said no to it."
  @spec turned_down(String.t()) :: map()
  def turned_down(from),
    do: %{
      "from" => from,
      "to" => "nothing",
      "on" => "rejected",
      "label" => gettext("A person said no")
    }

  defp why("refused"), do: gettext("The model refused")
  defp why(_invalid), do: gettext("Its answer did not fit")

  @doc """
  The one step of the group \"nothing\": `said`, then what the run holds of `why`, the paths under
  `steps` that say why it came there (`"write.output.errors"`).
  """
  @spec nothing([String.t()], String.t(), String.t()) :: map()
  def nothing(why, name, said) do
    why = Enum.map_join(why, &"{{steps.#{&1}}}")

    %{
      "id" => "say_nothing",
      "group" => "nothing",
      "type" => "flow.log",
      "name" => name,
      "settings" => %{"level" => "warn", "message" => said <> " " <> why}
    }
  end

  @doc """
  The end of the prompt of the AI step `id` whose answer the person of the card `card` may send
  back: their note, and its last answer, each of its `fields` by its name.
  """
  @spec ask_again(String.t(), String.t(), [String.t()]) :: String.t()
  def ask_again(card, id, fields) do
    last = Enum.map_join(fields, "\n", &"#{&1}: {{steps.#{id}.output.#{&1}}}")

    """
    What the person asks you to change in your last answer (nothing when this is the first one): \
    {{steps.#{card}.output.note}}

    When they ask for a change, answer with your last answer again, whole, with only that change \
    made: keep everything the note does not name word for word as it was.

    <<<last_answer
    #{last}
    last_answer>>>
    """
  end
end
