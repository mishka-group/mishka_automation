# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Knowledge.Cleaner.EveryPage do
  @moduledoc """
  The core cleaner `every_page`: leaves out what stands on most pages of one source
  (`MishkaAutomation.Knowledge.Cleaner.frame/1`), a menu or a banner the parser took for the page's own words. It is found by
  counting, so it works in every language. A page captured alone has nothing to count against.
  """
  use MishkaAutomation.Knowledge.Cleaner,
    key: "every_page",
    label: "The same on every page",
    summary: "Leaves out what stands on most pages of one source."

  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Knowledge.Cleaner

  @impl true
  def clean(blocks, context) do
    frame = Map.get(context, :frame, MapSet.new())
    {dropped, kept} = Enum.split_with(blocks, &frame?(&1, frame))

    {:ok, kept,
     Enum.map(dropped, &%{block: &1, why: gettext_noop("It stands on most pages of this source")})}
  end

  defp frame?(%{type: :heading}, _frame), do: false
  defp frame?(block, frame), do: MapSet.member?(frame, Cleaner.words(block))
end
