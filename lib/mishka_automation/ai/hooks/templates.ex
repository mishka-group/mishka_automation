# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.AI.Hooks.Templates do
  @moduledoc """
  The templates with AI steps, added to `"automation:templates"` as an extension adds its own
  (`MishkaAutomation.Template`): each `MishkaAutomation.AI.Template.*`. Stopping it in the installer
  takes them out of the gallery; workflows made from them stay.
  """
  use MishkaInstaller.Event.Hook, event: "automation:templates", initial: %{priority: 40}

  alias MishkaAutomation.AI.Template

  @templates [
    Template.UrlToDraft,
    Template.ModerateComments,
    Template.TranslateDocs,
    Template.DescribeImages,
    Template.NewsletterDraft,
    Template.RefreshPost,
    Template.SiteAudit,
    Template.TagTickets,
    Template.ReleaseNotes,
    Template.ReviewPull,
    Template.SaveArticle,
    Template.MeetingNotes,
    Template.AskNotes
  ]

  @doc "The templates it adds, in the order the gallery reads them."
  @spec templates() :: [module()]
  def templates, do: @templates

  @impl true
  def call(%{modules: modules} = data) when is_list(modules),
    do: {:reply, %{data | modules: modules ++ @templates}}

  def call(data), do: {:reply, data}
end
