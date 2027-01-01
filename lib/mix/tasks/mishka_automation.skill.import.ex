# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule Mix.Tasks.MishkaAutomation.Skill.Import do
  @shortdoc "Adds a SKILL.md folder as a skill of one site, or a global one"

  @moduledoc """
  Adds a folder kept in a repository, a `SKILL.md` and the files it names, as a skill (#262,
  `MishkaAutomation.Skills`):

      mix mishka_automation.skill.import skills/house-style --site example.com
      mix mishka_automation.skill.import skills/house-style --site example.com --live
      mix mishka_automation.skill.import skills/house-style --global --category support

  `--site` is the site's host, its frontend domain or its id; `--global` writes a skill every site
  reads instead. The folder's name is the skill's, the name its `SKILL.md` gives. A skill that is
  not there yet is added as a draft (version 1); one that is, gets a new draft version and its
  live one keeps working. `--live` makes the version it wrote live without the
  check of the examples that the Library asks for (`MishkaAutomation.Evals.OnSkill`). `--title`
  and `--category`, the name of one of the site's categories, are the Library's.

  A category the site does not have asks: put the skill in one that is there, or add it. With nobody
  to ask (no terminal, or `write_folder/3`) the skill goes to the first category shown, and the
  report says so, so an import never fails for its category
  (`MishkaAutomation.Skills.Categories`).

  It prints each file with its kind and its size in tokens. A folder that does not fit (no
  `SKILL.md`, a name taken, too many files or bytes) writes nothing and says why. It writes as the
  system, as a release's `bin/<app> rpc` would; the Library is where a person adds one.
  """

  use Mix.Task

  alias MishkaAutomation.Helpers.SiteNamed
  alias MishkaAutomation.{Skill, Skills}
  alias MishkaAutomation.Skills.Categories

  @switches [site: :string, global: :boolean, live: :boolean, title: :string, category: :string]

  @impl Mix.Task
  def run(args) do
    {opts, folders} = OptionParser.parse!(args, strict: @switches)
    Mix.Task.run("app.start")

    folders
    |> folder!()
    |> written!(where!(opts), Keyword.put(opts, :ask, &ask/2))
    |> report()
    |> Mix.shell().info()
  end

  @doc """
  Writes the folder at `dir` as a skill of `site_id` (nil: a global one) and answers the skill
  with its live or newest version's files, or the sentences that say why it did not. `ask` in `opts`
  answers a category the site does not have, from its name and the site's list: `:add`, the value of
  one that is there, or nil for the first one shown, which `note` in the answer then says.
  """
  @spec write_folder(String.t(), Ecto.UUID.t() | nil, keyword()) ::
          {:ok, %{skill: struct(), version: struct(), note: String.t() | nil}}
          | {:error, [String.t()]}
  def write_folder(dir, site_id, opts \\ []) do
    with {:ok, attrs} <- Skills.read_folder(dir) do
      {category, note} =
        placed(opts[:category], site_id, Keyword.get(opts, :ask, fn _name, _list -> nil end))

      attrs
      |> Map.merge(Map.new(Keyword.take(opts, [:title])))
      |> Map.merge(category)
      |> written(site_id, Path.basename(dir))
      |> live(Keyword.get(opts, :live, false))
      |> written_version(note)
    end
  end

  # Where the skill goes, for its write, and what to say when it is not where it was asked.
  defp placed(nil, _site_id, _ask), do: {%{}, nil}

  defp placed(name, site_id, ask) do
    list = Categories.list(site_id)

    case Categories.find(list, name) do
      %{value: value} -> {%{category: value}, nil}
      nil -> name |> ask.(list) |> answered(name, list)
    end
  end

  defp answered(:add, name, _list), do: {%{new_category: name}, nil}

  defp answered(value, _name, _list) when is_binary(value), do: {%{category: value}, nil}

  defp answered(nil, name, list) do
    first = Categories.first(list)

    {%{category: first},
     "There is no category \"#{name}\" here. The skill is in \"#{Categories.name(list, first)}\"."}
  end

  # A number is a category that is there, "a" adds it; anything else, or no terminal, is nil.
  defp ask(name, list) do
    shown = Categories.offered(list)
    add? = Categories.free(list, Categories.squished(name)) == :ok

    rows =
      shown
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {entry, at} -> "  #{at}) Put it in \"#{entry.name}\"" end)

    add = if add?, do: "\n  a) Add it", else: ""

    answer =
      Mix.shell().prompt("There is no category \"#{name}\" here.\n#{rows}#{add}\nWhich one?")

    picked(answer, shown, add?)
  end

  defp picked(answer, shown, add?) when is_binary(answer) do
    typed = String.trim(answer)

    case {Integer.parse(typed), typed} do
      {{at, ""}, _typed} when at > 0 -> get_in(shown, [Access.at(at - 1), :value])
      {:error, typed} when typed in ["a", "A"] and add? -> :add
      _nothing -> nil
    end
  end

  defp picked(_no_terminal, _shown, _add?), do: nil

  defp folder!([dir]) do
    if File.dir?(dir), do: dir, else: Mix.raise("No folder #{dir}.")
  end

  defp folder!(_folders),
    do: Mix.raise("Name one folder: mix mishka_automation.skill.import <folder> --site <host>")

  defp where!(opts) do
    case {Keyword.get(opts, :site), Keyword.get(opts, :global, false)} do
      {nil, true} -> nil
      {site, false} when is_binary(site) -> site!(site)
      _neither -> Mix.raise("Give one of --site <host> or --global.")
    end
  end

  defp site!(site) do
    case SiteNamed.id(site) do
      {:ok, id} -> id
      {:error, sentence} -> Mix.raise(sentence)
    end
  end

  defp written!(dir, site_id, opts) do
    case write_folder(dir, site_id, opts) do
      {:ok, written} -> written
      {:error, sentences} -> Mix.raise(Enum.join(List.wrap(sentences), "\n"))
    end
  end

  defp written(attrs, site_id, slug) do
    Skill
    |> Ash.Query.for_read(:taken, %{slug: slug, site_id: site_id}, authorize?: false)
    |> Ash.read!(authorize?: false)
    |> Enum.find(&(&1.site_id == site_id))
    |> write(attrs, site_id)
    |> sentences()
  end

  defp write(nil, attrs, site_id) do
    Skill
    |> Ash.Changeset.for_create(:master_create, Map.put(attrs, :site_id, site_id),
      authorize?: false
    )
    |> Ash.create(authorize?: false)
  end

  defp write(skill, attrs, _site_id) do
    skill
    |> Ash.Changeset.for_update(:master_new_version, attrs, authorize?: false)
    |> Ash.update(authorize?: false)
  end

  defp live({:ok, skill}, true) do
    skill = Ash.load!(skill, :last_version, authorize?: false)

    skill
    |> Ash.Changeset.for_update(
      :master_go_live,
      %{number: skill.last_version, unchecked: true},
      authorize?: false
    )
    |> Ash.update(authorize?: false)
    |> sentences()
  end

  defp live(result, _live?), do: result

  defp written_version({:ok, skill}, note) do
    skill = Ash.load!(skill, [:last_version, versions: :files], authorize?: false)
    version = Enum.find(skill.versions, &(&1.number == skill.last_version))
    {:ok, %{skill: skill, version: version, note: note}}
  end

  defp written_version(error, _note), do: error

  defp sentences({:error, error}) do
    error
    |> Ash.Error.to_error_class()
    |> Map.get(:errors)
    |> Enum.map(&Exception.message/1)
    |> then(&{:error, &1})
  end

  defp sentences(ok), do: ok

  defp report(%{skill: skill, version: version, note: note}) do
    state = if version.state == :live, do: "live", else: "a draft"
    where = if is_nil(skill.site_id), do: "every site", else: "its site"

    files =
      version.files
      |> Enum.sort_by(& &1.path)
      |> Enum.map_join("\n", &"  #{&1.path}: #{&1.kind}, #{&1.tokens} tokens")

    "#{note && note <> "\n"}Skill #{skill.slug}, version #{version.number} for #{where}, is #{state}:\n#{files}"
  end
end
