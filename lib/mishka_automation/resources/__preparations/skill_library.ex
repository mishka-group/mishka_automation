# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.SkillLibrary do
  @moduledoc """
  The Library's read of `MishkaAutomation.Skill` (#262): the skills of the site `site_id` and the
  global ones (every site's with no site), by name, those that hold the words `q`, or are in a
  category whose name holds them (`named`), and are of `category` when given, each with its site's name, its live files and tokens and its use counts of
  that site (every site's with no site), in one query:

    * `used_steps`: the steps that used it (`MishkaAutomation.SkillUse`'s `step_key`, once each);
    * `used_runs`: the runs whose steps reached it;
    * `loaded_runs`: the runs that loaded it.
  """

  use Ash.Resource.Preparation

  require Ash.Expr
  require Ash.Query

  @impl true
  def prepare(query, _opts, _context) do
    site_id = Ash.Query.get_argument(query, :site_id)
    uses = uses(site_id)

    query
    |> within(site_id)
    |> holding(
      Ash.Query.get_argument(query, :q),
      Ash.Query.get_argument(query, :category),
      Ash.Query.get_argument(query, :named)
    )
    |> Ash.Query.load([:files_count, :tokens, :call_tokens, :site_name])
    |> Ash.Query.aggregate(:used_steps, :count, :uses,
      field: :step_key,
      uniq?: true,
      query: uses,
      default: 0
    )
    |> Ash.Query.aggregate(:used_runs, :count, :uses,
      field: :run_id,
      uniq?: true,
      query: uses,
      default: 0
    )
    |> Ash.Query.aggregate(:loaded_runs, :count, :uses,
      field: :run_id,
      uniq?: true,
      query: Ash.Query.filter(uses, state == :loaded),
      default: 0
    )
    |> Ash.Query.sort(slug: :asc, id: :asc)
  end

  defp within(query, nil), do: query

  defp within(query, site_id),
    do: Ash.Query.filter(query, is_nil(site_id) or site_id == ^site_id)

  @doc """
  `query` of skills with those that hold `words`, or are in one of the categories `named`, whose
  names hold them, and are of `category`; nil for any.
  """
  @spec holding(Ash.Query.t(), String.t() | nil, String.t() | nil, [String.t()]) :: Ash.Query.t()
  def holding(query, words, category, named),
    do: query |> of_category(category) |> with_words(words, named)

  defp of_category(query, nil), do: query
  defp of_category(query, category), do: Ash.Query.filter(query, category == ^category)

  defp with_words(query, nil, _named), do: query

  defp with_words(query, words, named) do
    words = String.downcase(words)

    Ash.Query.filter(
      query,
      category in ^named or contains(string_downcase(slug), ^words) or
        contains(string_downcase(title), ^words) or contains(string_downcase(summary), ^words) or
        contains(string_downcase(site.name), ^words)
    )
  end

  defp uses(nil), do: Ash.Query.new(MishkaAutomation.SkillUse)

  defp uses(site_id),
    do: Ash.Query.filter(MishkaAutomation.SkillUse, site_id == ^site_id)
end
