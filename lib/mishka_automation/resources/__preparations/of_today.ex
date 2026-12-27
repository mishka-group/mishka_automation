# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Resources.Preparations.OfToday do
  @moduledoc """
  Keeps the rows made today, on the clock of the site that is read (`MishkaAutomation.SiteClock`).

      prepare MishkaAutomation.Resources.Preparations.OfToday
  """

  use Ash.Resource.Preparation

  require Ash.Query

  alias MishkaAutomation.SiteClock

  @impl true
  def prepare(query, _opts, context) do
    since = SiteClock.day_start(query.tenant || Map.get(context, :tenant))
    Ash.Query.filter(query, inserted_at >= ^since)
  end
end
