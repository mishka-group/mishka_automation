# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Checks.Numbers do
  @moduledoc """
  The numbers Checks and learning (#420) shows in more than one place, read once by the page
  (`MishkaAutomationWeb.Live.Admin.Dashboard.Checks.Index`) and handed to every section as
  `context.numbers` (`MishkaAutomationWeb.Checks.Section`), nil until they are read:

    * `findings`: `MishkaAutomation.Evals.Findings.counts/3`;
    * `lessons`: `MishkaAutomation.Learning.Lessons.counts/1`;
    * `ready`: the prompts a person may publish (`MishkaAutomation.Learning.Shadow.ready/1`);
    * `checks`, `month`, `care`: how many checks the packs have, how each did in the last 30 days and
      which need a look (`MishkaAutomation.Evals.CheckHealth`);
    * `spend`: what all of them cost and caught in those days (`MishkaAutomation.Evals.CheckSpend`).

  One the person may not read is nil. For a master who shows every site they are of all of them: `month` of
  the checks plugins bring, and each of `care` and `ready` with its `site_id`.

  Queries, whatever the number of sites: one for the findings, one for the lessons and two for the prompts,
  whenever something moves; and seven for the checks of a site (its packs, their last results, the month, what
  it cost), ten for those of every site, once a minute at most, or when a pack changed.
  """

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Evals.{CheckHealth, CheckSpend, EverySite, PackGates, Packs}
  alias MishkaAutomation.Evals.Findings, as: FindingRows
  alias MishkaAutomation.Learning.{Lessons, Shadow}
  alias MishkaAutomationWeb.Checks.Findings
  alias MishkaAutomationWeb.SidebarMenu
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @type t :: %{
          findings: map() | nil,
          lessons: map() | nil,
          ready: [map()] | nil,
          checks: non_neg_integer() | nil,
          month: %{CheckHealth.key() => CheckHealth.numbers()} | nil,
          care: [EverySite.care()] | nil,
          spend: CheckSpend.t() | nil
        }

  @doc "What reads them for `context`, a function the page runs off its process; `checks?` reads those of the checks too."
  @spec read(map(), boolean()) :: (-> map())
  def read(%{actor: actor, site_id: site_id}, checks?) do
    fn ->
      moving = %{
        findings: if(Findings.reads?(actor), do: FindingRows.counts(actor, site_id)),
        lessons: if(Lessons.may_read?(actor), do: Lessons.counts(actor)),
        ready: if(prompts?(actor), do: Shadow.ready(actor))
      }

      if checks?, do: Map.merge(moving, checks(site_id)), else: moving
    end
  end

  defp prompts?(actor),
    do:
      AccessPermissions.match?(actor, %{},
        permissions: SidebarMenu.permissions("automation.workflows")
      )

  defp checks(nil) do
    packs = Packs.shipped()

    %{
      checks: many(packs) + EverySite.added(),
      month: CheckHealth.month(packs, nil),
      care: EverySite.care(),
      spend: CheckSpend.month(nil)
    }
  end

  defp checks(site_id) do
    packs = Packs.all(site_id)
    last = packs |> Enum.map(& &1.key) |> PackGates.last(site_id)
    packs |> of_packs(last, site_id) |> Map.put(:spend, CheckSpend.month(site_id))
  end

  @doc "The numbers of `packs` of the site `site_id` alone, `last` what their newest gates said (`MishkaAutomation.Evals.PackGates`). Two queries."
  @spec of_packs([Packs.t()], %{String.t() => PackGates.t()}, String.t()) :: map()
  def of_packs(packs, last, site_id) do
    month = CheckHealth.month(packs, site_id)
    unsteady = Map.new(last, fn {key, %{unsteady: names}} -> {key, names} end)
    care = CheckHealth.care(packs, month, unsteady)

    %{checks: many(packs), month: month, care: Enum.map(care, &Map.put(&1, :site_id, site_id))}
  end

  defp many(packs), do: Enum.sum_by(packs, &length(&1.checks))

  @doc "What stands beside the word of a tab of the page, or nil: how many checks, and what waits in the others."
  @spec of_tab(t() | nil, String.t()) :: String.t() | pos_integer() | nil
  def of_tab(%{checks: count}, "checks") when is_integer(count) and count > 0, do: count

  def of_tab(%{findings: %{new: count}}, "findings") when count > 0,
    do: gettext("{$count} new", count: count)

  def of_tab(%{lessons: %{proposed: count}}, "lessons") when count > 0,
    do:
      gettext(".input {$count :number}\n.match $count\none {{1 waits}}\n* {{{$count} wait}}",
        count: count
      )

  def of_tab(%{ready: [_one | _more] = ready}, "prompts"),
    do: gettext("{$count} ready", count: length(ready))

  def of_tab(_numbers, _tab), do: nil
end
