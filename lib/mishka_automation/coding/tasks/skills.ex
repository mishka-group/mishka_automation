# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Coding.Tasks.Skills do
  @moduledoc """
  The skills of a coding task (#419): the rules of the site's Library its agent follows, whatever agent
  it is and whether a runner started it or a person.

  The task keeps which versions it was made with (`skills` of `MishkaAutomation.CodingTask`: name, title,
  number and id), never their text: a version's files do not change, so a later round, a second try and a
  person who starts it again read the same rules, and a version made live meanwhile is the next task's. The
  rules of a plugin's skill are its code's, with no id.

    * `for_agent/1` is what `tasks.context` says of them, and keeps their use for the step that made the
      task (`MishkaAutomation.Skills.Uses`);
    * `file/4` is what `tasks.skill` reads: a file a `SKILL.md` names, as an AI step may
      (`MishkaAutomation.Skills.file/3`), or the `SKILL.md` itself.

  A skill that is turned off is left out, as of an AI step. One whose version the Library holds no more is
  said as that.

  An agent's program cuts a long answer, so the rules sent with the task hold at most
  20,000 letters in all. The ones that do not fit are named, to be read first with `tasks.skill`,
  which answers a long text in parts.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding.Step.Job
  alias MishkaAutomation.{CodingTask, Scope, Skill, Skills, SkillUse}
  alias MishkaAutomation.Skills.{Access, Uses}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @letters 20_000
  @main "SKILL.md"

  @typedoc "Which version of a skill a task keeps; `version_id` is nil for a plugin's skill."
  @type row :: %{
          slug: String.t(),
          title: String.t(),
          version: pos_integer(),
          version_id: String.t() | nil
        }

  @doc "The most letters of rules sent with the task, and of one part of a file."
  @spec letters() :: pos_integer()
  def letters, do: @letters

  @doc """
  What a task keeps of the skills it is made with.

      iex> rows([%{slug: "tone", title: "Tone", version: 2, version_id: nil, instructions: "Be kind."}])
      [%{slug: "tone", title: "Tone", version: 2, version_id: nil}]
  """
  @spec rows([Skills.live()]) :: [row()]
  def rows(skills), do: Enum.map(skills, &row/1)

  @doc "The versions `task` keeps, by name. No query."
  @spec of(CodingTask.t()) :: [row()]
  def of(%{skills: skills}), do: Enum.map(skills, &row/1)

  defp row(%{"slug" => slug} = kept),
    do: %{
      slug: slug,
      title: kept["title"],
      version: kept["version"],
      version_id: kept["version_id"]
    }

  defp row(skill),
    do: %{
      slug: skill.slug,
      title: skill.title,
      version: skill.version,
      version_id: skill.version_id
    }

  @doc """
  The live versions of the skills `names` for a task a person makes on `site_id`, in the project and for
  the person `of` names: its site's and the global ones, and none somebody keeps for other work
  (`MishkaAutomation.Skills.Access`). Two queries.
  """
  @spec picked([String.t()], String.t(), Access.of()) :: {:ok, [row()]} | {:error, String.t()}
  def picked(names, site_id, of) do
    with {:ok, skills} <- Skills.live(site_id, Enum.uniq(names)),
         [] <- Access.kept_from(Enum.map(skills, & &1.slug), site_id, of) do
      {:ok, rows(skills)}
    else
      {:error, sentence} -> {:error, sentence}
      [title | _more] -> {:error, kept_for_others(title)}
    end
  end

  @doc """
  Whether `actor` may read the skills of `site_id`: a master or a person of the site, who holds what
  `MishkaAutomation.Skill` asks of a reader (`MishkaAutomation.Skill.readers/0`). `context` is that of the
  call, which says where it comes from. No query for a person whose permissions are read.
  """
  @spec reader?(map() | nil, String.t() | nil, map()) :: boolean()
  def reader?(actor, site_id, context \\ %{})
  def reader?(nil, _site_id, _context), do: false
  def reader?(_actor, nil, _context), do: false

  def reader?(actor, site_id, context) do
    (Scope.master?(actor) or actor.site_id == site_id) and
      AccessPermissions.match?(actor, context, permissions: Skill.readers())
  end

  defp kept_for_others(title),
    do:
      gettext("The skill {$title} is kept for other work. Ask who looks after it in the Library.",
        title: title
      )

  @doc """
  The rules of `task` as its agent reads them, `[]` for none: each skill by `name`, its `version`, `when`
  it applies, its `instructions` and the other `files` they name. Its uses are kept. No query for a task
  without skills.
  """
  @spec for_agent(CodingTask.t()) :: [map()]
  def for_agent(%{skills: []}), do: []

  def for_agent(%{site_id: site_id} = task) do
    read = Skills.kept(site_id, of(task))
    loaded(task, for({_row, %{} = skill} <- read, do: skill))

    {told, _left} =
      read
      |> Enum.reject(&match?({_row, %{off?: true}}, &1))
      |> Enum.map_reduce(@letters, &told/2)

    told
  end

  defp told({row, nil}, left),
    do:
      {%{
         name: row.slug,
         version: row.version,
         missing:
           "The Library of this site does not hold this version any more. Go on without it, and say so when you hand your work in."
       }, left}

  defp told({_row, skill}, left) do
    said = %{
      name: skill.slug,
      version: skill.version,
      when: skill.description,
      files: skill |> Skills.named() |> Enum.map(& &1.path)
    }

    case String.length(skill.instructions) do
      letters when letters <= left ->
        {Map.put(said, :instructions, skill.instructions), left - letters}

      _too_long ->
        {Map.put(
           said,
           :read_first,
           "Its instructions are too long to come along. Before you start, read them with tasks.skill: skill #{skill.slug}, path #{@main}."
         ), left}
    end
  end

  @doc """
  The file `path` of the skill `name` of `task`, its part number `part`: one its `SKILL.md` names, or the
  `SKILL.md` itself. `{:error, sentence}` for any other. What was read is kept on the use of the skill.
  One query, and one for the use.
  """
  @spec file(CodingTask.t(), String.t(), String.t(), pos_integer()) ::
          {:ok, map()} | {:error, String.t()}
  def file(task, name, path, part) do
    kept = Enum.filter(of(task), &(&1.slug == name))

    with [{row, %{off?: false} = skill}] <- Skills.kept(task.site_id, kept),
         %{text: text} = file <- text(skill, path) do
      if part == 1, do: was_read(task, name, file)
      {:ok, Map.merge(%{skill: name, version: row.version, path: path}, part(text, part))}
    else
      [] ->
        {:error, "This task has no skill #{name}: tasks.context names the ones it has."}

      [{_row, nil}] ->
        {:error, "The Library of this site does not hold the skill #{name} any more."}

      [{_row, _off}] ->
        {:error, "The skill #{name} is turned off: go on without it."}

      nil ->
        {:error, Skills.no_file(name, path)}
    end
  end

  defp text(skill, @main), do: %{text: skill.instructions, path: @main}
  defp text(skill, path), do: Skills.file([skill], skill.slug, path)

  defp part(text, part) do
    case {text |> String.length() |> Kernel./(@letters) |> ceil() |> max(1), part} do
      {1, _only} ->
        %{text: text}

      {parts, part} ->
        part = min(part, parts)
        text = String.slice(text, (part - 1) * @letters, @letters)
        more = if part < parts, do: "Read on with part #{part + 1}."
        %{text: text, part: part, parts: parts, next: more}
    end
  end

  # Only the step of a run has uses: a task of its own shows its skills on its page.
  defp loaded(task, skills) do
    with [_one | _more] <- skills,
         %{id: step_run_id, calculations: %{workflow_id: workflow_id}} <- Job.step_run(task) do
      Uses.record(
        skills,
        task |> about() |> Map.merge(%{step_run_id: step_run_id, workflow_id: workflow_id}),
        []
      )
    end
  end

  defp about(task), do: Map.take(task, [:site_id, :run_id, :step_id, :visit])

  defp was_read(_task, _name, %{path: @main}), do: :ok

  defp was_read(%{run_id: run_id} = task, name, %{path: path, tokens: tokens})
       when is_binary(run_id) do
    Uses.read(about(task), name, path)

    SkillUse
    |> Ash.Query.filter(
      run_id == ^run_id and step_id == ^task.step_id and visit == ^task.visit and
        skill_slug == ^name
    )
    |> Ash.bulk_update!(:file_read, %{path: path, more: tokens},
      tenant: task.site_id,
      authorize?: false,
      strategy: :atomic,
      notify?: true
    )

    :ok
  end

  defp was_read(task, name, %{path: path}), do: task |> about() |> Uses.read(name, path)
end
