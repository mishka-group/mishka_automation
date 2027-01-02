# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Skills.Categories do
  @moduledoc """
  The categories of a site's skills (#435), read in one place: `list/2`. The Library's chips and
  counts, the category field of New skill and a new version, the page of one skill, the search, the
  import task and the agent's tools all read it. A category only sorts the Library: it changes
  nothing about who may use a skill or what a model receives.

  ## Where one comes from

    * **Automation's own**: Writing, Engineering and Support.
    * **The site's own**, and those a master made for every site: the rows of
      `MishkaAutomation.SkillCategory`.
    * **A plugin's**: a skill of `"automation:skills"` that names a category brings it. One whose name
      is already in the list, whatever its case and spaces, falls into that one; any other is a
      category of its own while its plugin is there or a skill of the site uses it.

  ## What a skill keeps

  `MishkaAutomation.Skill`'s `category` holds a category's `value`: `"writing"`, `"engineering"` or
  `"support"`, the id of a row, or `"plugin:"` and a plugin's name in small letters. A rename
  therefore touches no skill, and a skill of a plugin's category keeps it after the plugin is gone.
  Whoever writes a skill may give the value or the name (`find/2`).

  ## Order and hiding

  `MishkaAutomation.SkillCategoryOrder` holds them, one row a site and one for every site. A site
  that arranged its own list keeps its own; until then the one for every site stands. A new
  category comes last. A hidden one is not offered in the field, and its chip stays while it holds
  a skill (`offered/2`, `chips/2`).

  ## For a developer

      config :mishka_automation, MishkaAutomation.Skills.Categories, name_length: 40, most: 30

  `name_length` is how long a name may be, `most` how many a site, or every site, may add.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  require Ash.Query

  alias MishkaAutomation.{Skill, SkillCategory, SkillCategoryOrder, Skills}
  alias MishkaGervaz.Form.Types.Field.Text

  @limits [name_length: 40, most: 30]
  @plugin "plugin:"

  @typedoc """
  One category: the `value` a skill keeps, its `name`, where it comes from (`kind`), the site it was
  made for (`site_id`, nil for every site), the `id` of its row, whether it is `hidden?`.
  """
  @type t :: %{
          value: String.t(),
          key: String.t(),
          name: String.t(),
          kind: :shipped | :own | :plugin,
          id: String.t() | nil,
          site_id: String.t() | nil,
          hidden?: boolean()
        }

  @doc "The values of the categories Automation ships."
  @spec shipped() :: [String.t()]
  def shipped, do: ["writing", "engineering", "support"]

  @doc "How long a name may be (`name_length`) and how many a scope may add (`most`)."
  @spec limits() :: %{name_length: pos_integer(), most: pos_integer()}
  def limits do
    @limits
    |> Keyword.merge(Application.get_env(:mishka_automation, __MODULE__, []))
    |> Map.new()
  end

  @doc """
  Every category of `site_id` in its order, the hidden ones among them; nil is the list for every
  site, without what a single site added. Three queries: the rows, the order, and the plugins' categories
  the skills still use. `folders` are the plugins' skills, when the caller read them
  (`MishkaAutomation.Skills.plugins/0`).
  """
  @spec list(String.t() | nil, [map()] | nil) :: [t()]
  def list(site_id, folders \\ nil) do
    SkillCategory
    |> held_for(site_id)
    |> Ash.read!(authorize?: false)
    |> listed(site_id, folders)
  end

  @doc "The list `list/2` answers, from the `rows` of `MishkaAutomation.SkillCategory` a caller read."
  @spec listed([struct()], String.t() | nil, [map()] | nil) :: [t()]
  def listed(rows, site_id, folders \\ nil) do
    made = shipped_entries() ++ row_entries(rows)
    brought = brought(folders || Skills.plugins(), made)
    left = left_behind(site_id, brought)

    site_id
    |> order()
    |> arranged(made ++ brought ++ left)
    |> told_apart()
  end

  # The rows of a scope: a site's with those for every site, or only the latter.
  defp held_for(query, nil), do: Ash.Query.filter(query, is_nil(site_id))

  defp held_for(query, site_id),
    do: Ash.Query.filter(query, is_nil(site_id) or site_id == ^site_id)

  defp shipped_entries do
    for {value, name} <- [
          {"writing", gettext("Writing")},
          {"engineering", gettext("Engineering")},
          {"support", gettext("Support")}
        ],
        do: entry(%{value: value, key: value, name: name, kind: :shipped})
  end

  defp row_entries(rows) do
    rows
    |> Enum.sort_by(&{is_binary(&1.site_id), &1.id})
    |> Enum.map(
      &entry(%{
        value: &1.id,
        key: &1.key,
        name: &1.name,
        kind: :own,
        id: &1.id,
        site_id: &1.site_id
      })
    )
  end

  defp entry(fields), do: Map.merge(%{id: nil, site_id: nil, hidden?: false}, fields)

  # The categories the plugins' skills name that no row and no shipped one holds, each once.
  defp brought(folders, made) do
    held = MapSet.new(made, & &1.key)

    folders
    |> Enum.map(&plugin_entry(&1.category))
    |> Enum.uniq_by(& &1.key)
    |> Enum.reject(&(&1.key == "" or MapSet.member?(held, &1.key)))
  end

  defp plugin_entry(name) do
    short = short(name)
    value = @plugin <> String.downcase(short)
    entry(%{value: value, key: key(short), name: short, kind: :plugin})
  end

  defp short(name), do: name |> squished() |> String.slice(0, limits().name_length)

  # A plugin's category whose plugin is gone stays while a skill of the site is in it.
  defp left_behind(site_id, brought) do
    values = Enum.map(brought, & &1.value)

    Skill
    |> Ash.Query.filter(string_starts_with(category, ^@plugin) and category not in ^values)
    |> skills_of(site_id)
    |> Ash.Query.distinct(:category)
    |> Ash.Query.select([:category])
    |> Ash.read!(authorize?: false)
    |> Enum.map(fn %{category: value} ->
      name = name_left(value)
      entry(%{value: value, key: key(name), name: name, kind: :plugin})
    end)
  end

  # With no site, those of every site.
  defp skills_of(query, nil), do: query
  defp skills_of(query, site_id), do: held_for(query, site_id)

  defp name_left(@plugin <> name), do: String.capitalize(name)

  @doc """
  How a site, or every site (nil), arranged its list: `places`, the values in order, and `hidden`,
  the values it hides. A site that did not say takes the one for every site.
  """
  @spec order(String.t() | nil) :: %{places: [String.t()], hidden: [String.t()]}
  def order(site_id) do
    rows =
      SkillCategoryOrder
      |> held_for(site_id)
      |> Ash.read!(authorize?: false)
      |> Enum.sort_by(&is_nil(&1.site_id))

    %{
      places: Enum.find_value(rows, [], & &1.places),
      hidden: Enum.find_value(rows, [], & &1.hidden)
    }
  end

  defp arranged(%{places: places, hidden: hidden}, entries) do
    at = places |> Enum.with_index() |> Map.new()

    entries
    |> Enum.map(&%{&1 | hidden?: &1.value in hidden})
    |> Enum.sort_by(&Map.get(at, &1.value, length(places)))
  end

  # A master may add for every site a name one site holds already: both stay, told apart.
  defp told_apart(entries) do
    twice = entries |> Enum.frequencies_by(& &1.key) |> Map.filter(fn {_key, n} -> n > 1 end)

    Enum.map(entries, fn
      %{kind: :own, site_id: nil, key: key} = entry when is_map_key(twice, key) ->
        %{entry | name: entry.name <> " " <> gettext("(every site)")}

      entry ->
        entry
    end)
  end

  @doc """
  What tells two names apart: small letters and no space, so "Customer  Care" and "customercare"
  are one category.

      iex> MishkaAutomation.Skills.Categories.key("Customer  Care")
      "customercare"
  """
  @spec key(String.t()) :: String.t()
  def key(name),
    do: name |> String.normalize(:nfkc) |> String.downcase() |> String.split() |> Enum.join()

  @doc "A name as it is kept: no space around it and one between two words."
  @spec squished(String.t()) :: String.t()
  def squished(name), do: name |> String.split() |> Enum.join(" ")

  @doc "The category of `list` that `given`, a value or a name, says; nil for none."
  @spec find([t()], String.t() | atom() | nil) :: t() | nil
  def find(_list, nil), do: nil

  def find(list, given) do
    given = to_string(given)
    wanted = key(given)

    Enum.find(list, &(&1.value == given)) || Enum.find(list, &(key(&1.name) == wanted))
  end

  @doc "The value a plugin's skill of the category `name` is shown under."
  @spec value([t()], String.t()) :: String.t()
  def value(list, name) do
    case find(list, short(name)) do
      %{value: value} -> value
      nil -> first(list)
    end
  end

  @doc "The name of the category `value`; one that is not in `list` is its own."
  @spec name([t()], String.t()) :: String.t()
  def name(list, value), do: Enum.find_value(list, value, &(&1.value == value and &1.name))

  @doc """
  The name of the category `value` alone, for a page that shows no list: one query for a category a
  site or a master added, none for another.
  """
  @spec title(String.t()) :: String.t()
  def title(@plugin <> _name = value) do
    Skills.plugins()
    |> brought(shipped_entries())
    |> Enum.find_value(name_left(value), &(&1.value == value and &1.name))
  end

  def title(value) do
    case Enum.find(shipped_entries(), &(&1.value == value)) do
      %{name: name} -> name
      nil -> row_name(value)
    end
  end

  defp row_name(id) do
    case Ash.get(SkillCategory, id, authorize?: false) do
      {:ok, %{name: name}} -> name
      {:error, _gone} -> id
    end
  end

  @doc "The category a skill gets when nobody picks one: the first shown."
  @spec first([t()]) :: String.t()
  def first(list) do
    case Enum.reject(list, & &1.hidden?) do
      [%{value: value} | _rest] -> value
      [] -> "writing"
    end
  end

  @doc "The categories a form offers: those shown, and `picked`, the one the skill is in now."
  @spec offered([t()], String.t() | nil) :: [t()]
  def offered(list, picked \\ nil), do: Enum.reject(list, &(&1.hidden? and &1.value != picked))

  @doc """
  Those of `counted`, the categories with their `count` (`MishkaAutomation.Skills.library/2`), the
  Library shows a chip for: the shown ones, those that hold a skill, and the one `picked`.
  """
  @spec chips([map()], String.t() | nil) :: [map()]
  def chips(counted, picked \\ nil),
    do: Enum.reject(counted, &(&1.hidden? and &1.count == 0 and &1.value != picked))

  @doc "The values of the categories whose name holds `words`, for the Library's search."
  @spec holding([t()], String.t() | nil) :: [String.t()]
  def holding(_list, nil), do: []

  def holding(list, words) do
    words = String.downcase(words)
    for entry <- list, String.contains?(String.downcase(entry.name), words), do: entry.value
  end

  @doc """
  Whether `name` is free in `list` for a new category, or the sentence that says why not: no letter
  or digit, a tag, too long, or a name the site has, a hidden one among them.
  """
  @spec free([t()], String.t()) :: :ok | {:error, String.t()}
  def free(list, name) do
    most = limits().name_length

    cond do
      key(name) == "" or not String.match?(name, ~r/[\p{L}\p{N}]/u) ->
        {:error, gettext("A category's name holds a letter or a digit.")}

      Text.plain_text(name) != {:ok, name} ->
        {:error, gettext("A category's name is plain text, without HTML tags.")}

      String.length(name) > most ->
        {:error, gettext("A category's name has at most {$most} characters.", most: most)}

      true ->
        list |> Enum.find(&(&1.key == key(name))) |> taken()
    end
  end

  defp taken(nil), do: :ok

  defp taken(%{hidden?: true, name: name}),
    do:
      {:error,
       gettext("{$name} is there already, hidden. Show it under Manage categories.", name: name)}

  defp taken(%{name: name}),
    do: {:error, gettext("{$name} is there already. Pick it, or use another name.", name: name)}

  @doc "The sentence for a category no one has: the names there are and how to add one."
  @spec unknown([t()], String.t()) :: String.t()
  def unknown(list, given) do
    names = list |> offered() |> Enum.map_join(", ", & &1.name)

    gettext(
      "No category {$given} here. There are {$names}. To add one, give its name as new_category.",
      given: given |> to_string() |> String.slice(0, limits().name_length),
      names: names
    )
  end
end
