# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Template.OtherLanguage do
  @moduledoc """
  The need of a template that translates (`MishkaAutomation.AI.Template.TranslateDocs`): the site
  publishes in more than one language (`MishkaCmsCore.Runtime.Languages.site/1`). An admin adds one
  in the settings of the CMS, General, Languages.
  """

  @behaviour MishkaAutomation.Template.Need

  alias MishkaCmsCore.Runtime.Languages

  @impl true
  def connected?(site_id), do: match?([_one, _other | _more], Languages.site(site_id))

  @impl true
  def path, do: "/admin/dashboard/settings?tab=general"
end
