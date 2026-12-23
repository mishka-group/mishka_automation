# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.Mail do
  @moduledoc """
  The need of every template with a step that sends an email (`MishkaAutomation.Template.Need`): the
  site's mail provider, which the CMS keeps under Settings, Email. No template lists it: its entry
  adds it (`MishkaAutomation.Template.Page.Entry`), a saved one's too.
  """

  @behaviour MishkaAutomation.Template.Need

  use Gettext, backend: MishkaCmsCore.Gettext

  @doc "The need, as an entry holds it."
  @spec need() :: map()
  def need,
    do: %{
      kind: :setup,
      check: __MODULE__,
      name: gettext("A mail provider"),
      help: gettext("An admin picks one under Settings, Email.")
    }

  @impl true
  def connected?(site_id), do: MishkaCmsCore.Mail.configured?(site_id)

  @impl true
  def path, do: "/admin/dashboard/settings?tab=email"
end
