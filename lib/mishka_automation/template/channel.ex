# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Channel do
  @moduledoc """
  The need of a template that sends through a channel (`MishkaAutomation.Template.Need`): the site has
  one to pick (`MishkaAutomation.Channel`). An admin makes it under Settings, Channels.
  """

  @behaviour MishkaAutomation.Template.Need

  alias MishkaAutomationWeb.Routes

  @impl true
  def connected?(site_id),
    do: Ash.exists?(MishkaAutomation.Channel, tenant: site_id, authorize?: false)

  @impl true
  def path, do: Routes.settings_path("channels")
end
