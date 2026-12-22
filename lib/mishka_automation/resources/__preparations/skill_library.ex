# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.SkillLibrary do
  @moduledoc """
  The Library's read of `MishkaAutomation.Skill` (#262): the skills of the site `site_id` and the
  global ones (the global ones alone with no site), by name, each with its live files and tokens
  and its use counts of that site (every site's with no site), in one query:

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
    |> Ash.Query.load([:files_count, :tokens, :call_tokens])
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
    |> Ash.Query.sort(slug: :asc)
  end

  defp within(query, nil), do: Ash.Query.filter(query, is_nil(site_id))

  defp within(query, site_id),
    do: Ash.Query.filter(query, is_nil(site_id) or site_id == ^site_id)

  defp uses(nil), do: Ash.Query.new(MishkaAutomation.SkillUse)

  defp uses(site_id),
    do: Ash.Query.filter(MishkaAutomation.SkillUse, site_id == ^site_id)
end
