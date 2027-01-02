# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.Page do
  @moduledoc """
  What the page of one skill (#65) reads: the skill itself (`read/2`), how much it is used
  (`counts/2`, `lately/2`, `used_by/3`), its files (`files/2`) and its versions (`versions/3`,
  `compare/3`).

  A skill is found by its folder's name, as an AI step names it: the site's own or a global one,
  read as the person (one query, with its counts, and one more each for who turned it off, whom
  it is kept for and a category the site added), else a plugin's. A plugin's skill has no rows:
  it is one version, read only, and says which package brings it (`plugin`).

  The uses are those of the person's site; for a master on All sites, of every site. Each list is
  read a page at a time.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{
    Events,
    People,
    Project,
    Skill,
    SkillFile,
    Skills,
    SkillUse,
    SkillVersion,
    Workflow
  }

  alias MishkaAutomation.Engine.Hooks
  alias MishkaAutomation.Evals.OnSkill
  alias MishkaAutomation.Skills.Categories
  alias MishkaAutomation.Workflow.Readable
  alias MishkaAutomationWeb.Pickers
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @writers ["admin:dashboard:automation:library", "admin:api:automation:library"]
  @per 20
  @lately 8
  @sites 20
  @most_lines 1_000

  @typedoc "A skill as its page shows it."
  @type t :: %{
          slug: String.t(),
          title: String.t(),
          summary: String.t(),
          category: String.t(),
          category_name: String.t(),
          source: :site | :global | :plugin,
          site_id: String.t() | nil,
          row: struct() | nil,
          folder: struct() | nil,
          plugin: String.t() | nil,
          live: pos_integer() | nil,
          draft: pos_integer() | nil,
          versions: non_neg_integer(),
          files: non_neg_integer(),
          tokens: non_neg_integer(),
          call_tokens: non_neg_integer(),
          kept: %{who: :projects | :owner, names: [String.t()]} | nil,
          off: %{at: DateTime.t(), why: String.t() | nil, by: String.t() | nil} | nil,
          updated_at: DateTime.t() | nil,
          editable?: boolean()
        }

  @typedoc "One file of a version: `loads` is when a step's model gets it."
  @type file :: %{
          path: String.t(),
          kind: atom(),
          tokens: non_neg_integer(),
          text: String.t(),
          about: String.t(),
          loads: :always | :asked | :never
        }

  @doc "How many rows one page of its versions or its steps' workflows holds."
  @spec per() :: pos_integer()
  def per, do: @per

  @doc """
  The skill named `slug` as `actor` reads it, or `:none`. For a master on All sites a name only
  sites hold answers `{:sites, sites}`, the sites that keep a skill of it (`%{id:, name:}`), so
  the page asks whose.
  """
  @spec read(String.t(), map()) :: {:ok, t()} | {:sites, [map()]} | :none
  def read(slug, actor) do
    case row(slug, actor) do
      %Skill{} = skill -> {:ok, of_row(skill, actor)}
      nil -> elsewhere(slug, actor)
    end
  end

  defp row(slug, actor) do
    Skill
    |> Ash.Query.for_read(:for_site, %{}, actor: actor, tenant: actor.site_id)
    |> Ash.Query.filter(slug == ^slug)
    |> Ash.Query.load([
      :files_count,
      :tokens,
      :call_tokens,
      :draft_version,
      :versions_count
    ])
    |> global_only(actor)
    |> Ash.read_one!()
  end

  # A master on All sites reads every site's rows too, and one name may be several sites'.
  defp global_only(query, %{site_id: nil}), do: Ash.Query.filter(query, is_nil(site_id))
  defp global_only(query, _actor), do: query

  defp elsewhere(slug, actor) do
    case {Enum.find(Skills.plugins(), &(&1.slug == slug)), actor.site_id} do
      {%{} = folder, _site} -> {:ok, of_plugin(folder, actor)}
      {nil, nil} -> on_sites(slug)
      {nil, _site} -> :none
    end
  end

  # Only a master reads with no site, so the names of the sites are theirs to see.
  defp on_sites(slug) do
    Skill
    |> Ash.Query.for_read(:taken, %{slug: slug, site_id: nil})
    |> Ash.Query.select([:id, :site_id])
    |> Ash.Query.load(:site)
    |> Ash.Query.limit(@sites)
    |> Ash.read!(authorize?: false)
    |> case do
      [] -> :none
      skills -> {:sites, Enum.map(skills, &%{id: &1.site_id, name: &1.site.name})}
    end
  end

  defp of_row(skill, actor) do
    source = if skill.site_id, do: :site, else: :global

    %{
      slug: skill.slug,
      title: skill.title,
      summary: skill.summary,
      category: skill.category,
      category_name: Categories.title(skill.category),
      source: source,
      site_id: skill.site_id,
      row: skill,
      folder: nil,
      plugin: nil,
      live: skill.live_version,
      draft: skill.draft_version,
      versions: skill.versions_count,
      files: skill.files_count,
      tokens: skill.tokens || 0,
      call_tokens: skill.call_tokens || 0,
      kept: kept(skill, actor),
      off: off(skill, actor),
      updated_at: skill.updated_at,
      editable?: writer?(actor) and skill.site_id == actor.site_id
    }
  end

  # Whom "Who may use it" keeps it for, by name: one more query, only for one that is kept.
  defp kept(%{who: :site}, _actor), do: nil

  defp kept(%{who: :projects} = skill, _actor) do
    names =
      Project
      |> Ash.Query.filter(id in ^skill.project_ids)
      |> Ash.Query.select([:name, :slug])
      |> Ash.Query.sort(name: :asc, id: :asc)
      |> Ash.read!(tenant: skill.site_id, authorize?: false)
      |> Enum.map(&Pickers.project_name/1)

    %{who: :projects, names: names}
  end

  defp kept(%{who: :owner, owner_id: id}, actor) do
    name = if id, do: [id] |> People.by_id(actor) |> get_in([id, :name])
    %{who: :owner, names: List.wrap(name)}
  end

  defp off(%{off_at: nil}, _actor), do: nil

  # Who turned it off, as this reader may see them: one more query, only then.
  defp off(%{off_by_id: id} = skill, actor) do
    by = if id, do: [id] |> People.by_id(actor) |> get_in([id, :name])
    %{at: skill.off_at, why: skill.off_reason, by: by}
  end

  defp of_plugin(folder, actor) do
    categories = Categories.list(actor.site_id)
    category = Categories.value(categories, folder.category)

    %{
      slug: folder.slug,
      title: folder.title,
      summary: folder.summary,
      category: category,
      category_name: Categories.name(categories, category),
      source: :plugin,
      site_id: nil,
      row: nil,
      folder: folder,
      plugin: package(folder.slug),
      live: 1,
      draft: nil,
      versions: 1,
      files: length(folder.files),
      tokens: Enum.sum_by(folder.files, & &1.tokens),
      call_tokens: Skills.call_tokens(folder),
      kept: nil,
      off: nil,
      updated_at: nil,
      editable?: false
    }
  end

  # The package whose hook on "automation:skills" adds it: each hook is asked alone.
  defp package(slug) do
    Enum.find_value(Hooks.of_event(Events.skills()), fn %{module: module} ->
      with {:reply, %{skills: skills}} when is_list(skills) <- module.call(%{skills: []}),
           true <- Enum.any?(skills, &(Skills.name_of(&1) == slug)) do
        to_string(Application.get_application(module) || inspect(module))
      else
        _another -> nil
      end
    end)
  end

  @doc "Whether `actor` may write the skills of their site: the Library's area."
  @spec writer?(map()) :: boolean()
  def writer?(actor), do: AccessPermissions.match?(actor, %{}, permissions: @writers)

  ## How much it is used

  @doc """
  The steps that used the skill, the runs that reached it, and those that loaded it: one query
  (`MishkaAutomation.Skills.counts/2`), with `workflows`, how many name it now, in another.
  """
  @spec counts(t(), map()) :: map()
  def counts(skill, actor) do
    {:ok, %{count: workflows}} = skill.slug |> holding(actor) |> read_page(1, true)

    skill.slug
    |> Skills.counts(actor.site_id)
    |> Map.put(:workflows, workflows)
  end

  @doc "The latest uses, newest first, each with its step's and its workflow's name. One query."
  @spec lately(t(), map()) :: [struct()]
  def lately(skill, actor) do
    SkillUse
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: actor.site_id)
    |> Ash.Query.filter(skill_slug == ^skill.slug)
    |> Ash.Query.load([:step_name, :workflow_name])
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(@lately)
    |> Ash.read!()
  end

  @doc """
  The steps that name the skill, of the `shown` newest changed workflows that hold one, with how
  many workflows there are (`count`): each `%{workflow_id:, workflow:, site:, step:, type:,
  draft_only?:, share:}`, `share` the percent of the runs that reached the step and loaded it, nil
  before its first. Two queries. A workflow is read whatever the person may see of it, as a tool's
  Used by does: it says why the skill cannot be removed.
  """
  @spec used_by(t(), map(), pos_integer()) :: %{steps: [map()], count: non_neg_integer()}
  def used_by(skill, actor, shown \\ @per) do
    {:ok, %{results: workflows, count: count}} =
      skill.slug
      |> holding(actor)
      |> Ash.Query.select([:id, :name, :draft])
      |> Ash.Query.load([:site_name, live_version: [:definition]])
      |> read_page(shown, true)

    steps = Enum.flat_map(workflows, &steps(&1, skill.slug))
    shares = shares(skill.slug, Enum.map(steps, & &1.key), actor.site_id)

    %{steps: Enum.map(steps, &Map.put(&1, :share, shares[&1.key])), count: count}
  end

  defp holding(slug, actor),
    do:
      Ash.Query.for_read(Workflow, :holding_skill, %{slug: slug},
        tenant: actor.site_id,
        authorize?: false
      )

  defp read_page(query, limit, count),
    do: Ash.read(query, authorize?: false, page: [limit: limit, count: count])

  defp steps(workflow, slug) do
    live = named(workflow.live_version && workflow.live_version.definition, slug)
    draft = named(Readable.of(workflow), slug)

    for {id, step} <- Enum.sort_by(Map.merge(live, draft), &elem(&1, 0)) do
      %{
        key: "#{workflow.id}:#{id}",
        workflow_id: workflow.id,
        workflow: workflow.name,
        site: workflow.site_name,
        step: step["name"] || id,
        type: type(step["type"]),
        draft_only?: not Map.has_key?(live, id)
      }
    end
  end

  defp named(%{"steps" => steps}, slug) when is_list(steps) do
    for %{"id" => id, "settings" => %{"skills" => skills}} = step <- steps,
        is_list(skills) and slug in skills,
        into: %{},
        do: {id, step}
  end

  defp named(_no_steps, _slug), do: %{}

  defp type(key) do
    case MishkaAutomation.Plugins.fetch(:step_types, key) do
      {:ok, module} -> module.info().label
      :error -> key
    end
  end

  defp shares(_slug, [], _site_id), do: %{}

  defp shares(slug, keys, site_id) do
    counts =
      SkillUse
      |> Ash.Query.for_read(:counts, %{slug: slug, site_id: site_id})
      |> Ash.aggregate!(Enum.flat_map(keys, &reached_and_loaded/1), authorize?: false)

    for key <- keys,
        runs = counts[{:runs, key}],
        runs > 0,
        into: %{},
        do: {key, round(counts[{:loaded, key}] * 100 / runs)}
  end

  defp reached_and_loaded(key) do
    [
      {{:runs, key}, :count, field: :run_id, uniq?: true, query: [filter: [step_key: key]]},
      {{:loaded, key}, :count,
       field: :run_id, uniq?: true, query: [filter: [step_key: key, state: :loaded]]}
    ]
  end

  ## Its files and versions

  @doc """
  The files a step's model gets of the skill, `SKILL.md` first: its live version's, or its draft's
  before the first one is live. One query; none for a plugin's.
  """
  @spec files(t(), map()) :: [file()]
  def files(skill, actor), do: files(skill, skill.live || skill.draft, actor)

  @doc "The files of the version `number`, `SKILL.md` first. One query; none for a plugin's skill."
  @spec files(t(), pos_integer() | nil, map()) :: [file()]
  def files(%{folder: %{files: files}}, _number, _actor), do: described(files)

  def files(skill, number, actor),
    do: skill |> files_of([number], actor) |> Enum.map(&elem(&1, 1)) |> described()

  defp files_of(%{row: row}, numbers, actor) do
    SkillFile
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: row.site_id)
    |> Ash.Query.filter(version.skill_id == ^row.id and version.number in ^numbers)
    |> Ash.Query.load(:version_number)
    |> Ash.read!()
    |> Enum.map(&{&1.version_number, &1})
  end

  defp described(files) do
    instructions = Enum.find_value(files, "", &(&1.path == "SKILL.md" and body(&1.text)))

    files
    |> Enum.sort_by(&{&1.path != "SKILL.md", &1.path})
    |> Enum.map(fn file ->
      file
      |> Map.take([:path, :kind, :tokens, :text])
      |> Map.merge(%{about: about(file), loads: loads(file.path, instructions)})
    end)
  end

  defp body(text) do
    case Skills.parse(text) do
      {:ok, %{instructions: instructions}} -> instructions
      {:error, _said} -> text
    end
  end

  defp loads("SKILL.md", _instructions), do: :always

  defp loads(path, instructions),
    do: if(Skills.named?(instructions, path), do: :asked, else: :never)

  # Nobody writes down what a file holds, so it is said by its first line of words.
  defp about(%{path: "SKILL.md"}), do: gettext("When it applies, and the rules")

  defp about(%{text: text}) do
    text
    |> String.split("\n", trim: true)
    |> Enum.find_value("", fn line ->
      case String.trim(line, "#") |> String.trim() do
        "" -> nil
        words -> String.slice(words, 0, 160)
      end
    end)
  end

  @doc """
  The `shown` newest versions, each with who wrote it (`by_name`) and who made it live although the
  examples said no (`anyway_name`). One query, one more when a master wrote one, and one for the names
  of the latter.
  """
  @spec versions(t(), map(), pos_integer()) :: [map()]
  def versions(skill, actor, shown \\ @per)
  def versions(%{row: nil}, _actor, _shown), do: []

  def versions(skill, actor, shown) do
    skill
    |> versions_of(actor)
    |> Ash.Query.sort(number: :desc)
    |> Ash.Query.limit(shown)
    |> Ash.read!()
    |> with_names(actor)
  end

  @doc "The two versions a comparison sets side by side, the older first, as `versions/3` reads them."
  @spec pair(t(), {pos_integer(), pos_integer()}, map()) :: [map()]
  def pair(%{row: %Skill{}} = skill, {older, newer}, actor) do
    skill
    |> versions_of(actor)
    |> Ash.Query.filter(number in ^[older, newer])
    |> Ash.Query.sort(number: :asc)
    |> Ash.read!()
    |> with_names(actor)
  end

  defp versions_of(%{row: row}, actor) do
    SkillVersion
    |> Ash.Query.for_read(:read, %{}, actor: actor, tenant: row.site_id)
    |> Ash.Query.filter(skill_id == ^row.id)
    |> Ash.Query.load(by: [:email, :name])
  end

  defp with_names(versions, actor) do
    anyway = for %{evals: %{"anyway_by" => id}} <- versions, do: id
    people = if anyway == [], do: %{}, else: People.by_id(anyway, actor)

    versions
    |> Enum.zip_with(People.names(versions, :by, actor), &Map.put(&1, :by_name, &2))
    |> Enum.map(
      &Map.put(&1, :anyway_name, get_in(people, [(&1.evals || %{})["anyway_by"], :name]))
    )
  end

  @doc "Where the draft of `skill` stands with the examples of the workflows that use it (`MishkaAutomation.Evals.OnSkill.look/2`), nil without a draft."
  @spec tried(t()) :: OnSkill.t() | nil
  def tried(%{row: %Skill{} = row, draft: number}) when is_integer(number),
    do: OnSkill.look(row, number)

  def tried(_skill), do: nil

  @doc "What those examples said last (`MishkaAutomation.Evals.OnSkill.standing/1`)."
  @spec standing(t()) :: map()
  def standing(%{slug: slug, site_id: site_id}),
    do: OnSkill.standing(%{slug: slug, site_id: site_id})

  @doc """
  What changed from the version `older` to `newer`, a file at a time, `SKILL.md` first: each
  `%{path:, state:, lines:}` with `state` `:same`, `:changed`, `:added`, `:removed` or `:long` (a
  changed file of more than #{@most_lines} lines, not compared line by line) and `lines` the
  changed lines as `{:del | :ins, text}`. One query.
  """
  @spec compare(t(), {pos_integer(), pos_integer()}, map()) :: [map()]
  def compare(skill, {older, newer}, actor) do
    read = files_of(skill, [older, newer], actor)
    before = for {^older, file} <- read, into: %{}, do: {file.path, file.text}
    now = for {^newer, file} <- read, into: %{}, do: {file.path, file.text}

    before
    |> Map.merge(now)
    |> Map.keys()
    |> Enum.sort_by(&{&1 != "SKILL.md", &1})
    |> Enum.map(&changed(&1, before[&1], now[&1]))
  end

  defp changed(path, text, text), do: %{path: path, state: :same, lines: []}
  defp changed(path, nil, _text), do: %{path: path, state: :added, lines: []}
  defp changed(path, _text, nil), do: %{path: path, state: :removed, lines: []}

  defp changed(path, before, now) do
    {before, now} = {String.split(before, "\n"), String.split(now, "\n")}

    case length(before) > @most_lines or length(now) > @most_lines do
      true ->
        %{path: path, state: :long, lines: []}

      false ->
        lines =
          for {mark, lines} <- List.myers_difference(before, now),
              mark != :eq,
              line <- lines,
              do: {mark, line}

        %{path: path, state: :changed, lines: lines}
    end
  end
end
