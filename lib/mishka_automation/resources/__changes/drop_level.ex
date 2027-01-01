# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.DropLevel do
  @moduledoc """
  Drops a workflow one level by itself once its raise ended (`level_until`): the draft's level
  follows, and the level's why says the day it ended in the site's time zone,
  which the ledger keeps. The level it arrives at has the end it had when the workflow was raised from
  it (`MishkaAutomation.Workflow.RaiseBack.put_end/2`), so one that has passed drops it again on the
  next tick.
  A workflow whose raise was lowered or that is already at level 1 stays as it is. The draft is the
  workflow's newest (`MishkaAutomation.Resources.Changes.Draft.put_newest/3`).

  With `why: :failures` (`MishkaAutomation.Workflow :drop_for_failures`) it drops one level because
  its last runs ended failed in a row (the argument `failed`, how many): a raise running ends
  with it the same way, and the why says how many failed. With `why: :checks` (`:drop_for_checks`) its checks held its
  last runs in a row: the why names the runs (`held_runs` of the argument `evidence`) and the `checks`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft
  alias MishkaAutomation.SiteClock
  alias MishkaAutomation.Workflow.RaiseBack
  alias MishkaCmsCore.Localized

  @impl true
  def change(%{data: %{level: level}} = changeset, [why: :failures], _context) when level > 1 do
    failed = Changeset.get_argument(changeset, :failed)

    drop(
      changeset,
      plain("default", gettext_noop("By itself: {$n} runs in a row failed."), n: failed)
    )
  end

  def change(%{data: %{level: level}} = changeset, [why: :checks], _context) when level > 1 do
    %{"held_runs" => held} = Changeset.get_argument(changeset, :evidence)

    drop(
      changeset,
      plain(
        "default",
        gettext_noop("By itself: its checks held {$n} runs in a row ({$runs}): {$checks}."),
        n: length(held),
        runs: Enum.map_join(held, ", ", &"##{&1["number"]}"),
        checks: changeset |> Changeset.get_argument(:checks) |> Enum.join(", ")
      )
    )
  end

  def change(
        %{data: %{level_until: %DateTime{} = until, level: level}} = changeset,
        _opts,
        _context
      )
      when level > 1,
      do:
        drop(
          changeset,
          plain("default", gettext_noop("By itself: the raise ended on {$day}."),
            day: Localized.date(until, :MMMd, time_zone: SiteClock.zone(changeset.data))
          )
        )

  def change(changeset, _opts, _context),
    do: Changeset.force_change_attribute(changeset, :level_until, nil)

  defp drop(%{data: %{level: level}} = changeset, why) do
    changeset
    |> Draft.put_newest(&Draft.in_block(&1.draft, "limits", "level", min(&1.level, level - 1)))
    |> Changeset.force_change_attributes(%{level: level - 1, level_reason: why})
    |> RaiseBack.put_end(level - 1)
  end
end
