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
  live one keeps working. `--live` makes the version it wrote live: no eval suite checks the
  steps that use a skill yet (#43), so this is the confirm the Library would ask for. `--title`
  and `--category` (`writing`, `engineering`, `support`) are the Library's.

  It prints each file with its kind and its size in tokens. A folder that does not fit (no
  `SKILL.md`, a name taken, too many files or bytes) writes nothing and says why. It writes as the
  system, as a release's `bin/<app> rpc` would; the Library is where a person adds one.
  """

  use Mix.Task

  require Ash.Query

  alias MishkaAutomation.{Skill, Skills}
  alias MishkaCmsCore.Runtime.Site

  @switches [site: :string, global: :boolean, live: :boolean, title: :string, category: :string]

  @impl Mix.Task
  def run(args) do
    {opts, folders} = OptionParser.parse!(args, strict: @switches)
    Mix.Task.run("app.start")

    folders
    |> folder!()
    |> written!(where!(opts), opts)
    |> report()
    |> Mix.shell().info()
  end

  @doc """
  Writes the folder at `dir` as a skill of `site_id` (nil: a global one) and answers the skill
  with its live or newest version's files, or the sentences that say why it did not.
  """
  @spec write_folder(String.t(), Ecto.UUID.t() | nil, keyword()) ::
          {:ok, %{skill: struct(), version: struct()}} | {:error, [String.t()]}
  def write_folder(dir, site_id, opts \\ []) do
    with {:ok, attrs} <- Skills.read_folder(dir) do
      attrs
      |> Map.merge(Map.new(Keyword.take(opts, [:title, :category])))
      |> written(site_id, Path.basename(dir))
      |> live(Keyword.get(opts, :live, false))
      |> written_version()
    end
  end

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
    Site
    |> Ash.Query.for_read(:read_any, %{}, authorize?: false)
    |> named(site, uuid(site))
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %Site{id: id}} -> id
      {:ok, nil} -> Mix.raise("No site has the host or id #{site}.")
      {:error, error} -> Mix.raise(Exception.message(error))
    end
  end

  # Ecto.UUID.cast/1 takes any 16-byte binary as a raw id, so a host such as "example12345.com" would be one.
  defp uuid(site) when byte_size(site) == 36, do: Ecto.UUID.cast(site)
  defp uuid(_site), do: :error

  defp named(query, _site, {:ok, id}), do: Ash.Query.filter(query, id == ^id)

  defp named(query, site, :error),
    do: Ash.Query.filter(query, host == ^site or frontend_domain == ^site)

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
      %{number: skill.last_version, confirm: true},
      authorize?: false
    )
    |> Ash.update(authorize?: false)
    |> sentences()
  end

  defp live(result, _live?), do: result

  defp written_version({:ok, skill}) do
    skill = Ash.load!(skill, [:last_version, versions: :files], authorize?: false)
    {:ok, %{skill: skill, version: Enum.find(skill.versions, &(&1.number == skill.last_version))}}
  end

  defp written_version(error), do: error

  defp sentences({:error, error}) do
    error
    |> Ash.Error.to_error_class()
    |> Map.get(:errors)
    |> Enum.map(&Exception.message/1)
    |> then(&{:error, &1})
  end

  defp sentences(ok), do: ok

  defp report(%{skill: skill, version: version}) do
    state = if version.state == :live, do: "live", else: "a draft"
    where = if is_nil(skill.site_id), do: "every site", else: "its site"

    files =
      version.files
      |> Enum.sort_by(& &1.path)
      |> Enum.map_join("\n", &"  #{&1.path}: #{&1.kind}, #{&1.tokens} tokens")

    "Skill #{skill.slug}, version #{version.number} for #{where}, is #{state}:\n#{files}"
  end
end
