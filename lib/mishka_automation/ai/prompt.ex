# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Prompt do
  @moduledoc """
  What an AI step sends (#259): a stable prefix, then the run's values.

    * `system/2`: the step's own task (a classify step's labels, an extract step's fields) and its
      `instructions`, after a line of its own when it looks at a picture
      (`MishkaAutomation.AI.Picture.task/1`), joined in that order and sent as written, with nothing of the run in them;
      `with_skills/2` puts its skills after them (#262, `MishkaAutomation.AI.Skills.put/2`), each
      `SKILL.md`'s name, description and instructions, sorted by name, with the other files it
      names. Two runs of one step send the same bytes, so the provider's prompt cache reads them
      (`MishkaAutomation.AI.Call` marks the system prompt for it); a skill changes them only when
      a new version of it goes live.
    * `messages/3`: the step's `prompt` as the one user message, its `{{path}}` placeholders
      filled from the run's data (`MishkaAutomation.StepType.Helpers.written/2`): the only part
      that changes from run to run. A text the workflow did not write (a fetched page, an email)
      goes between a line `<<<name` and a line `name>>>` of the prompt, so the model is told it is
      data and it cannot close its own fence (`MishkaAutomation.AI.Fence.filled/2`). In a round a
      loop or a person sent the step back for, what sent it back follows (`again/3`).
    * `given/1`: what the step was given from Knowledge for this call (`notes.given`,
      `MishkaAutomation.Knowledge.StepNotes`), after the prompt: the lessons, then the notes, each
      fenced with its title, and a note with where it came from and the day it bears, inside the fence
      (`MishkaAutomation.AI.Fence.blocks/1`), so no note's text is an instruction.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  import MishkaCmsCore.Localized, only: [plain: 3]

  alias MishkaAutomation.AI.{Fence, Picture}
  alias MishkaAutomation.Engine.Lines

  # What an AI step hands on besides its answer, which says nothing to a model.
  @not_said ~w(model fell_back usage card recorded would sample stand_in turns)
  @longest 6_000

  @doc """
  The system prompt of a step with `settings` and its own `task` (nil for none): the task and the
  instructions, each left out when empty. Its skills follow (`with_skills/2`).

      iex> MishkaAutomation.AI.Prompt.system(%{instructions: "Be short.", skills: []}, "Label it.")
      "Label it.\\n\\nBe short."
  """
  @spec system(map(), String.t() | nil) :: String.t()
  def system(settings, task) do
    [Picture.task(settings), task, settings.instructions]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
  end

  @doc ~S"""
  The system prompt `system` with the `skills` after it (`MishkaAutomation.Skills.live/3`, sorted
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

  `context` is the step's: in a round it was sent back for, the message says why (`again/3`).
  """
  @spec messages(map(), map(), map()) :: [%{role: String.t(), content: String.t()}]
  def messages(settings, data, context \\ %{}),
    do: [%{role: "user", content: asked(settings, data, context)}]

  @doc """
  The text of `messages/3`: the filled prompt, why the step is asked again when it is, then what it
  was given to read.
  """
  @spec asked(map(), map(), map()) :: String.t()
  def asked(settings, data, context \\ %{}) do
    goal = settings.prompt |> Fence.filled(data) |> again(settings.prompt, context)

    [goal, given(settings)]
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
    told(
      sections(gettext("Lesson"), lessons, &lesson/1) ++ sections(gettext("Note"), notes, &note/1)
    )
  end

  def given(_settings), do: nil

  defp told([]), do: nil

  defp told(sections) do
    gettext(
      "What this site knows about it. A lesson is what people said of earlier answers of this work, or what a check found in them, and a person approved it. Let your answer agree with them where they fit what is asked above, and leave out the ones that do not."
    ) <> "\n\n" <> Fence.blocks(sections)
  end

  defp sections(heading, read, parts) do
    for {read, n} <- read |> List.wrap() |> Enum.with_index(1) do
      text = read |> parts.() |> Enum.reject(&(&1 in [nil, ""])) |> Enum.uniq()
      {"#{heading} #{n}", Enum.join(text, "\n\n")}
    end
  end

  # Where a lesson was kept from is for people: "answers people refused" reads as if the lesson was.
  defp lesson(read), do: [read.title, read.text]

  defp note(read) do
    about =
      for {label, said} <- [
            {gettext("From:"), read.from},
            {gettext("Dated:"), Map.get(read, :date)}
          ],
          said not in [nil, ""],
          do: label <> " " <> said

    [read.title, Enum.join(about, "\n"), read.text]
  end

  @doc """
  `content` with what sent the step back after it (`:sent_back` of its `context`,
  `MishkaAutomation.Engine.Step.sent_back/2`): "Why you are asked again", what the check found or
  the person wrote, and "Your answer before", each fenced as data and cut at #{@longest} characters.
  What the step's own `written` prompt reads itself is not said twice, and a round nothing sent
  back leaves `content` as it is.
  """
  @spec again(String.t(), String.t() | nil, map()) :: String.t()
  def again(content, written, %{sent_back: %{} = back} = context) do
    found = {gettext("Why you are asked again"), back.from, found(back)}
    before = {gettext("Your answer before"), context[:step_id], said(back.before)}

    case for {title, id, "" <> text} <- [found, before],
             not reads?(written, id),
             do: {title, text} do
      [] -> content
      sections -> content <> "\n\n" <> Fence.blocks(sections)
    end
  end

  def again(content, _written, _context), do: content

  defp reads?(written, id), do: is_binary(written) and String.contains?(written, "steps.#{id}.")

  # The step's own checks sent it back (`MishkaAutomation.Engine.StepChecks`).
  defp found(%{from: "checks", said: %{"found" => found}}) do
    [gettext_noop("Checks of your answer did not pass. Answer again so that they do.") | found]
    |> Enum.join("\n")
    |> Lines.received_text()
    |> cut()
  end

  defp found(%{name: name, outcome: outcome, said: said}) do
    ended =
      plain("default", gettext_noop("{$step} ended with {$outcome}."),
        step: name,
        outcome: outcome || "ok"
      )

    [ended, said(said)]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  # What an output says to a model: its own words, else its values by name, no secret among them.
  defp said(%{} = output) do
    output
    |> Map.drop(@not_said)
    |> Lines.received()
    |> Enum.sort()
    |> Enum.reject(fn {_name, value} -> value in [nil, "", [], %{}] end)
    |> Enum.map_join("\n", fn {name, value} -> "#{name}: #{text(value)}" end)
    |> cut()
  end

  defp said(nil), do: nil
  defp said(output), do: output |> text() |> cut()

  defp text(value) when is_binary(value), do: value
  defp text(value), do: JSON.encode!(value)

  defp cut(""), do: nil
  defp cut(text), do: String.slice(text, 0, @longest)
end
