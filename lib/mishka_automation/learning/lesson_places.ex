# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Learning.LessonPlaces do
  @moduledoc """
  The places one lesson may be given, as a person picks them (#422): its step, its workflow, the repository it came
  from, its project and the whole site, the narrowest first, each by its name, with its address and what is in it.

  | Place | Its name | What it holds |
  |---|---|---|
  | step | the step's | nothing more |
  | workflow | the workflow's | its AI steps and its coding agents that read lessons |
  | repository | its code host with `owner/name` | the coding agents that work for its project |
  | project | the project's | its workflows, and the coding agents that work for it |
  | site | "The whole site" | the same, of the site |

  A coding agent here is a paired machine whose agent takes tasks, as the Agents page counts them; in a workflow it
  is a Coding agent step. A project's workflows are counted, never listed.

  Who waits for an answer is offered what the lesson's request lets them pick
  (`MishkaAutomation.Knowledge.Share.options/5`), and nobody who may not decide is offered a place. Of a lesson that was
  approved or retired there is one place, the one it reaches.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.Coding.Machines.Open
  alias MishkaAutomation.Coding.Step.Session
  alias MishkaAutomation.Helpers.Reads
  alias MishkaAutomation.Knowledge.{Share, StepNotes}
  alias MishkaAutomation.{KnowledgeMemory, KnowledgeNote, KnowledgeShareRequest, Plugins}
  alias MishkaAutomation.{Project, Workflow}
  alias MishkaAutomationWeb.Routes

  @typedoc """
  A place: `value` is what `MishkaAutomation.Learning.Lessons.approve/3` takes, `line` says who reads a lesson there, and
  `holds` is what `counts` says in words, nil for nothing.
  """
  @type place :: %{
          value: String.t(),
          scope: atom(),
          name: String.t(),
          path: String.t() | nil,
          line: String.t(),
          holds: String.t() | nil,
          counts: %{optional(atom()) => non_neg_integer()}
        }

  @doc """
  The places of the lesson `id`, or of one already read, for `actor` on their site; `[]` for one they may not read.
  The same few queries however large the site is.
  """
  @spec places(String.t() | map(), map()) :: [place()]
  def places(%{id: id}, actor), do: places(id, actor)

  def places(id, %{site_id: site_id} = actor) do
    KnowledgeNote
    |> Ash.Query.filter(id == ^id and kind == :lesson)
    |> Ash.Query.load([
      :memory,
      project: Ash.Query.select(Project, [:id, :name]),
      about_workflow: Ash.Query.select(Workflow, [:id, :name, :draft]),
      share_requests: Ash.Query.filter(KnowledgeShareRequest, state == :open)
    ])
    |> Ash.read_one!(actor: actor, tenant: site_id)
    |> case do
      nil -> []
      note -> note |> targets(actor) |> shaped(note)
    end
  end

  defp targets(%{share_requests: [request | _none]} = note, actor) do
    case Share.may_share?(actor) do
      true -> Share.options(request, note, note.memory, site_memory(note))
      false -> []
    end
  end

  # One that waits with nobody asked about it reaches nobody.
  defp targets(%{state: :needs_approval}, _actor), do: []
  defp targets(note, _actor), do: [%{scope: note.scope, memory_id: note.memory_id}]

  defp site_memory(%{memory: %{kind: :shared}}), do: nil
  defp site_memory(%{site_id: site_id}), do: site_memory_id(site_id)

  @doc "The site's own memory, where a lesson for the whole site is kept. One query."
  @spec site_memory_id(String.t()) :: String.t() | nil
  def site_memory_id(site_id), do: site_memories([site_id])[site_id]

  @doc "The own memory of each site of `site_ids`, by the site. One query, none for no site."
  @spec site_memories([String.t()]) :: %{optional(String.t()) => String.t()}
  def site_memories([]), do: %{}

  def site_memories(site_ids) do
    KnowledgeMemory
    |> Reads.every_site()
    |> Ash.Query.filter(kind == :shared and site_id in ^site_ids)
    |> Ash.Query.distinct(:site_id)
    |> Ash.Query.distinct_sort(inserted_at: :asc)
    |> Ash.Query.select([:id, :site_id])
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.site_id, &1.id})
  end

  defp shaped([], _note), do: []

  defp shaped(targets, note) do
    scopes = Enum.map(targets, & &1.scope)
    workflows = workflows(scopes, note)
    agents = agents(scopes, note)

    for %{scope: scope} = target <- targets do
      counts = counts(scope, note, workflows, agents)

      %{
        value: Share.value(target),
        scope: scope,
        name: name(scope, note),
        path: path(scope, note),
        line: Share.ask_line(scope),
        holds: holds(counts),
        counts: counts
      }
    end
  end

  # Both numbers in one query, and only when a place shows them.
  defp workflows(scopes, %{site_id: site_id, project_id: project_id}) do
    asked =
      for scope <- scopes, scope in [:project, :site] do
        open = Ash.Query.filter(Workflow, listed and is_nil(archived_at))

        query =
          if scope == :site, do: open, else: Ash.Query.filter(open, project_id == ^project_id)

        {scope, :count, query: query}
      end

    case asked do
      [] -> %{}
      asked -> Ash.aggregate!(Workflow, asked, tenant: site_id, authorize?: false)
    end
  end

  defp agents(scopes, %{site_id: site_id, project_id: project_id}) do
    case Enum.any?(scopes, &(&1 in [:repository, :project, :site])) do
      false ->
        %{}

      true ->
        takers = Open.takers(site_id)
        of_project = Enum.count(takers, &(project_id in &1))

        %{site: length(takers), project: of_project, repository: of_project}
    end
  end

  defp counts(:workflow, note, _workflows, _agents) do
    reading = note |> steps() |> Enum.filter(&StepNotes.reads_lessons?/1)
    coding = Plugins.key(Session)
    {coding, ai} = Enum.split_with(reading, &(&1["type"] == coding))
    %{ai_steps: length(ai), coding_agents: length(coding)}
  end

  defp counts(:repository, _note, _workflows, agents), do: %{coding_agents: agents.repository}

  defp counts(scope, _note, workflows, agents) when scope in [:project, :site],
    do: %{workflows: workflows[scope], coding_agents: agents[scope]}

  defp counts(_step, _note, _workflows, _agents), do: %{}

  defp holds(counts) do
    said =
      for part <- [:ai_steps, :workflows, :coding_agents],
          count = counts[part],
          count > 0 or part == :workflows,
          do: counted(part, count)

    case said do
      [] -> nil
      [one] -> one
      [one, two] -> gettext("{$one} and {$two}", one: one, two: two)
    end
  end

  defp counted(:ai_steps, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 AI step}}\n* {{{$count} AI steps}}",
        count: count
      )

  defp counted(:workflows, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 workflow}}\n* {{{$count} workflows}}",
        count: count
      )

  defp counted(:coding_agents, count),
    do:
      gettext(
        ".input {$count :number}\n.match $count\none {{1 coding agent}}\n* {{{$count} coding agents}}",
        count: count
      )

  @doc """
  The place `scope` of the lesson `note` by its own name: the step's, the workflow's, the repository's, the
  project's; "The whole site" and what is not loaded by the words of `MishkaAutomation.Knowledge.Share.ask_name/1`.
  """
  @spec name(atom(), map()) :: String.t()
  def name(:step, %{about_step_id: id} = note) do
    note |> steps() |> Enum.find_value(&(&1["id"] == id && &1["name"])) || Share.ask_name(:step)
  end

  def name(:workflow, %{about_workflow: %{name: name}}) when is_binary(name), do: name
  def name(:repository, %{about_repository: name}) when is_binary(name), do: name
  def name(:project, %{project: %{name: name}}) when is_binary(name), do: name
  def name(scope, _note), do: Share.ask_name(scope)

  defp steps(%{about_workflow: %{draft: %{"steps" => steps}}}) when is_list(steps), do: steps
  defp steps(_note), do: []

  defp path(:step, %{about_workflow: %{id: id}}), do: Routes.workflow_path(id)
  defp path(:workflow, %{about_workflow: %{id: id}}), do: Routes.workflow_path(id)
  # The tasks are filtered by the repository as its host names it.
  defp path(:repository, %{about_repository: key}),
    do: Routes.agents_path(repo: key |> String.split("/", parts: 2) |> List.last())

  defp path(:project, %{project: %{}}), do: Routes.projects_path()
  defp path(_site, _note), do: nil
end
