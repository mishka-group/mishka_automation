# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.Access do
  @moduledoc """
  "Who may use it" of a skill (#65, `MishkaAutomation.Skill`'s `who`): which workflows may start to
  name it. Every one of the site is the default; else those of the projects it names, or those its
  owner owns. A global skill reads the same on each site, and a plugin's is everybody's.

  It holds where a skill is picked, where a workflow is published and where a person makes a coding task
  (`kept_from/3`), never in a run: a workflow
  whose live version names the skill goes on using it, and its Audit says so. `shut/3` tells the
  two apart.
  """

  require Ash.Query

  alias MishkaAutomation.{Skill, Skills, Workflow}

  @typedoc "A workflow as this asks about it: its project and the person who owns it."
  @type of :: %{project_id: String.t() | nil, owner_id: String.t() | nil}

  @doc """
  Whether a workflow of `of` may start to use `skill` (its `who`, `project_ids`, `owner_id`).

      iex> skill = %{who: :projects, project_ids: ["blog"], owner_id: nil}
      iex> MishkaAutomation.Skills.Access.open?(skill, %{project_id: "blog", owner_id: "me"})
      true
      iex> MishkaAutomation.Skills.Access.open?(skill, %{project_id: "shop", owner_id: "me"})
      false
  """
  @spec open?(map(), of()) :: boolean()
  def open?(%{who: :site}, _of), do: true
  def open?(%{who: :projects, project_ids: ids}, %{project_id: id}), do: id in ids

  def open?(%{who: :owner, owner_id: owner}, %{owner_id: id}),
    do: not is_nil(owner) and owner == id

  @doc """
  The project and owner of the workflow `workflow_id` of `site_id`; one not saved yet (nil) is in
  no project and `viewer`'s. One query for a saved one.
  """
  @spec of(String.t() | nil, String.t(), map() | nil) :: of()
  def of(nil, _site_id, viewer), do: %{project_id: nil, owner_id: viewer && viewer.id}

  def of(workflow_id, site_id, _viewer) do
    Workflow
    |> Ash.Query.filter(id == ^workflow_id)
    |> Ash.Query.select([:project_id, :owner_id])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil -> %{project_id: nil, owner_id: nil}
      workflow -> Map.take(workflow, [:project_id, :owner_id])
    end
  end

  @doc """
  The skills `steps` (a draft's, text keys) name that the workflow `workflow_id` of `site_id` may
  not start to use, as `%{step:, slug:, title:, live?:}`, `live?` when that step of its live version
  names it already. One query, none when no step names a skill, and the workflow with its
  live version when one is kept for some workflows.
  """
  @spec shut([map()], String.t() | nil, String.t(), map() | nil) :: [map()]
  def shut(steps, workflow_id, site_id, viewer),
    do: judged(steps, workflow_id, site_id, viewer).shut

  @doc """
  `shut/4`, and the named skills that no run of `site_id` finds: no site or global skill of that name has a
  live version, and no plugin ships it (`missing`, each `%{step:, slug:}`), and those that are live and turned
  off, whose rules every run goes on without (`off`, each `%{step:, slug:, title:}`). The same queries.
  """
  @spec judged([map()], String.t() | nil, String.t(), map() | nil) :: %{
          shut: [map()],
          missing: [map()],
          off: [map()]
        }
  def judged(steps, workflow_id, site_id, viewer) do
    named = for step <- steps, slug <- named(step), do: {step["id"], slug}
    rows = rows(site_id, named |> Enum.map(&elem(&1, 1)) |> Enum.uniq())

    %{
      shut: kept_out(named, rows, workflow_id, site_id, viewer),
      missing: missing(named, rows),
      off: off(named, rows)
    }
  end

  defp off(named, rows) do
    for {step, slug} <- named,
        %{off_at: %DateTime{}, live_version: number, title: title} when is_integer(number) <-
          [rows[slug]],
        do: %{step: step, slug: slug, title: title}
  end

  defp kept_out(named, rows, workflow_id, site_id, viewer) do
    case Map.reject(rows, fn {_slug, skill} -> skill.who == :site end) do
      kept when kept == %{} -> []
      kept -> refused(named, kept, workflow(workflow_id, site_id, viewer))
    end
  end

  # The plugins are asked only for a name no live row has.
  defp missing(named, rows) do
    case Enum.reject(named, fn {_step, slug} -> rows[slug] && rows[slug].live_version end) do
      [] ->
        []

      left ->
        shipped = Enum.map(Skills.plugins(), & &1.slug)
        for {step, slug} <- left, rows[slug] || slug not in shipped, do: %{step: step, slug: slug}
    end
  end

  @doc """
  The titles of the skills `slugs` that work of `of` on `site_id` may not start to use: a coding task a
  person makes, which has no live version that names one already. One query, none for `[]`.
  """
  @spec kept_from([String.t()], String.t(), of()) :: [String.t()]
  def kept_from(slugs, site_id, of),
    do: for({_slug, skill} <- rows(site_id, slugs), not open?(skill, of), do: skill.title)

  defp named(%{"settings" => %{"skills" => slugs}}) when is_list(slugs), do: slugs
  defp named(_step), do: []

  # The named skills of the site and the global ones, by name.
  defp rows(_site_id, []), do: %{}

  defp rows(site_id, slugs) do
    Skill
    |> Ash.Query.for_read(:library, %{site_id: site_id})
    |> Ash.Query.unset([:load, :aggregates, :sort])
    |> Ash.Query.filter(slug in ^slugs)
    |> Ash.Query.select([:slug, :title, :who, :project_ids, :owner_id, :live_version, :off_at])
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.slug, &1})
  end

  defp workflow(nil, site_id, viewer), do: {of(nil, site_id, viewer), MapSet.new()}

  defp workflow(id, site_id, _viewer) do
    Workflow
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:project_id, :owner_id])
    |> Ash.Query.load(live_version: [:definition])
    |> Ash.read_one!(tenant: site_id, authorize?: false)
    |> case do
      nil ->
        {%{project_id: nil, owner_id: nil}, MapSet.new()}

      workflow ->
        steps = (workflow.live_version && workflow.live_version.definition["steps"]) || []
        live = for step <- List.wrap(steps), slug <- named(step), do: {step["id"], slug}
        {workflow, MapSet.new(live)}
    end
  end

  defp refused(named, kept, {of, live}) do
    for {step, slug} = pair <- named,
        %{} = skill <- [kept[slug]],
        not open?(skill, of),
        do: %{step: step, slug: slug, title: skill.title, live?: MapSet.member?(live, pair)}
  end
end
