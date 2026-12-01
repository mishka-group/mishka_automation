# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.JoinRules.All do
  @moduledoc "The core join rule `all` (the default): the group is done when every branch succeeded."
  @behaviour MishkaAutomation.JoinRule
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "all"
  @impl true
  def label, do: gettext("Every branch")
  @impl true
  def summary, do: gettext("Waits for every branch.")
  @impl true
  def settings, do: nil
  @impl true
  def met?(%{ok: ok, total: total}, _options), do: ok >= total
end

defmodule MishkaAutomation.JoinRules.Count do
  @moduledoc """
  The core join rule `count`: the group is done when `needed` branches **succeeded** (the
  join's `count`, owner 2026-12-01); the branches still running are then skipped. When every
  branch ended first, it ends as succeeded and hands every entry on.
  """
  @behaviour MishkaAutomation.JoinRule
  use Gettext, backend: MishkaCmsCore.Gettext

  @impl true
  def key, do: "count"
  @impl true
  def label, do: gettext("A number of them")
  @impl true
  def summary, do: gettext("Done once that many branches succeeded; the rest are skipped.")
  @impl true
  def settings, do: nil
  @impl true
  def met?(%{ok: ok, needed: needed}, _options), do: ok >= needed
end
