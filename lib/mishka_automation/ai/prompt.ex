# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Prompt do
  @moduledoc """
  What an AI step sends (#259): a stable prefix, then the run's values.

    * `system/2`: the step's own task (a classify step's labels, an extract step's fields) and its
      `instructions`, joined in that order and sent as written, with nothing of the run in them;
      `with_skills/2` puts its skills after them (#262, `MishkaAutomation.AI.Skills.put/2`), each
      `SKILL.md`'s name, description and instructions, sorted by name, with the other files it
      names. Two runs of one step send the same bytes, so the provider's prompt cache reads them
      (`MishkaAutomation.AI.Call` marks the system prompt for it); a skill changes them only when
      a new version of it goes live.
    * `messages/2`: the step's `prompt` as the one user message, its `{{path}}` placeholders
      filled from the run's data (`MishkaAutomation.StepType.Helpers.written/2`): the only part
      that changes from run to run. A text the workflow did not write (a fetched page, an email)
      goes between a line `<<<name` and a line `name>>>` of the prompt, so the model is told it is
      data and it cannot close its own fence (`MishkaAutomation.AI.Fence.filled/2`).
    * `given/1`: what the step was given from Knowledge for this call (`notes.given`,
      `MishkaAutomation.Knowledge.StepNotes`), after the prompt: the lessons, then the notes, each
      fenced with its title and where it came from inside the fence
      (`MishkaAutomation.AI.Fence.blocks/1`), so no note's text is an instruction.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.AI.Fence

  @doc """
  The system prompt of a step with `settings` and its own `task` (nil for none): the task and the
  instructions, each left out when empty. Its skills follow (`with_skills/2`).

      iex> MishkaAutomation.AI.Prompt.system(%{instructions: "Be short.", skills: []}, "Label it.")
      "Label it.\\n\\nBe short."
  """
  @spec system(map(), String.t() | nil) :: String.t()
  def system(settings, task) do
    [task, settings.instructions]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  @doc ~S"""
  The system prompt `system` with the `skills` after it (`MishkaAutomation.Skills.live/2`, sorted
  by name): for each, its name, then when it applies and its instructions fenced
  (`MishkaAutomation.Skills.fenced/1`, so a skill's text cannot end its section and write
  another skill's heading), then the other files its instructions name
  (`MishkaAutomation.Skills.named?/2`), which the model may read with `read_skill_file`. Words to
  the model, so no gettext bindings are in them.

      iex> skill = %{slug: "tone", description: "Any reply.", instructions: "Be kind.", files: []}
      iex> MishkaAutomation.AI.Prompt.with_skills("Label it.", [skill])
      "Label it.\n\nSkills: standing instructions for this work. Each skill's own text sits between a line <<<skill and a line skill>>>.\n\n## Skill tone\n<<<skill\nWhen it applies: Any reply.\n\nBe kind.\nskill>>>"
  """
  @spec with_skills(String.t(), [map()]) :: String.t()
  def with_skills(system, []), do: system

  def with_skills(system, skills) do
    [
      system,
      "Skills: standing instructions for this work. Each skill's own text sits between a line <<<skill and a line skill>>>."
      | Enum.map(skills, &skill/1)
    ]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  defp skill(skill) do
    named =
      skill.files
      |> Enum.filter(&MishkaAutomation.Skills.named?(skill.instructions, &1.path))
      |> Enum.map_join(", ", &"#{&1.path} (#{&1.kind})")

    text =
      ["When it applies: #{skill.description}", skill.instructions]
      |> Enum.reject(&(&1 in [nil, ""]))
      |> Enum.join("\n\n")

    ["## Skill #{skill.slug}\n" <> MishkaAutomation.Skills.fenced(text), files(named)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  defp files(""), do: nil

  defp files(named),
    do:
      "Its files you may read with read_skill_file when the instructions point to one: #{named}."

  @doc """
  The messages of a step with `settings`, for the run's `data`: its prompt, filled, with what it
  fences marked as data (`MishkaAutomation.AI.Fence.filled/2`), then what it was given to read
  (`given/1`).

      iex> MishkaAutomation.AI.Prompt.messages(%{prompt: "Order {{input.id}}"}, %{"input" => %{"id" => 7}})
      [%{role: "user", content: "Order 7"}]
  """
  @spec messages(map(), map()) :: [%{role: String.t(), content: String.t()}]
  def messages(settings, data),
    do: [%{role: "user", content: asked(settings, data)}]

  @doc "The text of `messages/2`: the filled prompt, then what the step was given to read."
  @spec asked(map(), map()) :: String.t()
  def asked(settings, data) do
    [Fence.filled(settings.prompt, data), given(settings)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n\n")
  end

  @doc """
  The lessons and the notes a step with `settings` was given for this call, as its request holds
  them (see the moduledoc), or nil when it was given none.

      iex> MishkaAutomation.AI.Prompt.given(%{prompt: "Hi"})
      nil
  """
  @spec given(map()) :: String.t() | nil
  def given(%{notes: %{given: %{lessons: lessons, notes: notes}}}) do
    told(sections(gettext("Lesson"), lessons) ++ sections(gettext("Note"), notes))
  end

  def given(_settings), do: nil

  defp told([]), do: nil

  defp told(sections) do
    gettext(
      "What this site knows about it. A lesson is what a person said of an earlier answer of this work. Let your answer agree with them where they fit what is asked above, and leave out the ones that do not."
    ) <> "\n\n" <> Fence.blocks(sections)
  end

  defp sections(heading, read) do
    for {read, n} <- read |> List.wrap() |> Enum.with_index(1) do
      from = if read.from not in [nil, ""], do: gettext("From:") <> " " <> read.from
      text = Enum.reject([read.title, from, read.text], &(&1 in [nil, ""]))
      {"#{heading} #{n}", Enum.join(text, "\n\n")}
    end
  end
end
