# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Theme.Parts.Translations do
  @moduledoc """
  The words of the site's templates in each of its languages (`MishkaCmsCore.Runtime.Translation`).
  A word nobody has translated yet stays behind: the runtime writes that row itself.
  """
  use MishkaAutomation.Theme.Part,
    key: "translations",
    label: "Translations",
    summary: "The words of its templates in each language.",
    order: 80,
    resource: MishkaCmsCore.Runtime.Translation,
    identity: [:language, :key],
    fields: [:language, :key, :value]

  @impl true
  def travels?(%{value: value}), do: value not in [nil, ""]
end
