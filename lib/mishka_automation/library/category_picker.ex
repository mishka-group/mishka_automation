# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Library.CategoryPicker do
  @moduledoc """
  The category field of a skill's forms (#435, `MishkaAutomation.Library.SkillForm` and
  `SkillVersionForm`): the site's categories (`MishkaAutomation.Skills.Categories`) as a list that is
  searched and read a page at a time, with `Add "<typed name>"` as its last row while no category has
  that name.

  Picking that row adds nothing yet. The form holds the name (`new:<name>`), and its save adds the
  category and puts the skill in it, in one step (`MishkaAutomation.Skill`'s `new_category`); a form
  that is left adds none. A typed name that is hidden on the site is said so in the list.

  A mishka_gervaz relation loader; a field of the form that has a resource is read as
  mishka_gervaz reads it.
  """

  use MishkaGervaz.Form.Web.DataLoader.RelationLoader
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Skills.Categories
  alias MishkaAutomationWeb.{FormState, Pickers}
  alias MishkaGervaz.Form.Web.DataLoader.RelationLoader

  @new "new:"

  @doc "The options of the field: the categories shown, and the one the skill is in when it is hidden."
  @spec options(map()) :: [{String.t(), String.t()}]
  def options(state), do: state |> list() |> offered(state)

  @doc "What `picked` in the form means for the skill's write: a category, or the name of a new one."
  @spec params(String.t() | nil) :: map()
  def params(none) when none in [nil, ""], do: %{}
  def params(@new <> name), do: %{new_category: name}
  def params(picked), do: %{category: picked}

  @doc "The category a form opens with for `site_id`: the first one shown."
  @spec first(String.t() | nil) :: String.t()
  def first(site_id), do: site_id |> Categories.list() |> Categories.first()

  def search_options(field, state, text, opts \\ [])

  def search_options(%{name: :category} = field, state, text, opts) do
    list = list(state)
    found = list |> offered(state) |> RelationLoader.matching_options(text)
    {shown, more?} = RelationLoader.page_of(found, field, Keyword.get(opts, :page, 1))

    {:ok, if(more?, do: shown, else: shown ++ added(list, found, text)), more?}
  end

  def search_options(field, state, text, opts), do: super(field, state, text, opts)

  def resolve_selected(%{name: :category}, state, picked) do
    options = options(state)

    {:ok,
     for value <- List.wrap(picked), label = label(value, options), is_binary(label) do
       {label, value}
     end}
  end

  def resolve_selected(field, state, picked), do: super(field, state, picked)

  defp label(@new <> name, _options), do: name
  defp label(value, options), do: Enum.find_value(options, &(elem(&1, 1) == value && elem(&1, 0)))

  defp list(state), do: state |> Pickers.site_id() |> Categories.list()

  defp offered(list, state) do
    picked = FormState.value(state, :category, nil)
    for entry <- Categories.offered(list, picked), do: {entry.name, entry.value}
  end

  # The last row: the typed name as a new category, the one it is already, or nothing for no name.
  defp added(list, found, text) do
    name = Categories.squished(text)

    case {Categories.free(list, name), Categories.find(list, name)} do
      {:ok, _none} -> [{gettext("Add \"{$name}\"", name: name), @new <> name}]
      {_taken, %{hidden?: false} = there} -> [{there.name, there.value}] -- found
      _hidden_or_no_name -> []
    end
  end
end
