# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Plugins.ProjectsPage do
  @moduledoc """
  The Projects page's own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.projects` like any other
  extension's, so another extension adds a button or a card the same way:

    * `:header_action`: `new` (10), "New project", for a holder of the project area;
    * `:panel`: `people` (10, area `project`), the people of the project its drawer shows
      (`MishkaAutomationWeb.Projects.People`). A panel is a LiveComponent given the project as
      `record` and `%{actor:, site_id:}` as `context`, drawn in that drawer in `order`.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Live.Admin.Dashboard.Projects.Index
  alias MishkaAutomationWeb.Projects.People

  @page "automation.projects"
  @projects ["admin:dashboard:automation:project", "admin:dashboard:automation:*"]

  @impl true
  def call(%{page: @page, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ header_actions()}}

  def call(%{page: @page, kind: :panel, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ panels()}}

  def call(data), do: {:reply, data}

  @doc "The page's own buttons in its head."
  @spec header_actions() :: [map()]
  def header_actions do
    [
      %{
        key: "new",
        label: gettext_noop("New project"),
        order: 10,
        icon: "plus",
        permissions: @projects,
        handle: {Index, :open_new}
      }
    ]
  end

  @doc "The page's own cards of a project's drawer."
  @spec panels() :: [map()]
  def panels do
    [
      %{
        key: "people",
        label: gettext_noop("People"),
        order: 10,
        area: "project",
        component: People
      }
    ]
  end
end
