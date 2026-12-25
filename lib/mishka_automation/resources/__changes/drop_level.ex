# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Changes.DropLevel do
  @moduledoc """
  Drops a workflow one level by itself once its raise ended (`level_until`): the draft's level
  follows, the raise is cleared, and the level's why says the day it ended in the site's time zone,
  which the ledger keeps.
  A workflow whose raise was lowered or that is already at level 1 stays as it is.

  With `why: :failures` (`MishkaAutomation.Workflow :drop_for_failures`) it drops one level because
  its last runs ended failed in a row (the argument `failed`, how many): a raise running ends
  with it, and the why says how many failed. With `why: :checks` (`:drop_for_checks`) its checks held its
  last runs in a row: the why names the runs (`held_runs` of the argument `evidence`) and the `checks`.
  """

  use Ash.Resource.Change
  use Gettext, backend: MishkaCmsCore.Gettext
  import MishkaCmsCore.Localized, only: [plain: 3]

  alias Ash.Changeset
  alias MishkaAutomation.Resources.Changes.Draft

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
            day: until |> in_zone(changeset.data.site_id) |> Calendar.strftime("%-d %b")
          )
        )

  def change(changeset, _opts, _context),
    do: Changeset.force_change_attribute(changeset, :level_until, nil)

  # The day the raise ended as the site's people read it, in the site's time zone.
  defp in_zone(until, site_id) do
    case DateTime.shift_zone(until, MishkaAutomation.Run.List.zone(site_id)) do
      {:ok, shifted} -> shifted
      {:error, _zone} -> until
    end
  end

  defp drop(%{data: %{level: level}} = changeset, why) do
    draft = put_in(changeset.data.draft, [Access.key("limits", %{}), "level"], level - 1)

    changeset
    |> Draft.put(draft)
    |> Changeset.force_change_attributes(%{level: level - 1, level_until: nil, level_reason: why})
  end
end
