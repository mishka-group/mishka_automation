# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.RunsPage do
  @moduledoc """
  The Runs page's (#29) own buttons in its head, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.runs` like any other
  extension's, so the page draws its head from the parts alone and another extension's button sits
  among them by its `order`:

    * `export` (10): opens the export window (`MishkaAutomation.RunExport`);
    * `all_workflows` (20, `tone: :primary`, drawn as the page's primary button): goes to the
      Workflows page.

  The context of every part is `%{actor:, site_id:}`.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @page MishkaAutomation.Events.runs_page()
  @export_window "export-window"
  @workflows "/admin/dashboard/automation/workflows"

  @impl true
  def call(%{page: @page, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ header_actions()}}

  def call(data), do: {:reply, data}

  @doc "The page's own buttons in its head."
  @spec header_actions() :: [map()]
  def header_actions do
    [
      %{
        key: "export",
        label: gettext_noop("Export"),
        order: 10,
        icon: "download",
        handle: {__MODULE__, :export}
      },
      %{
        key: "all_workflows",
        label: gettext_noop("All workflows"),
        order: 20,
        icon: "flow",
        tone: :primary,
        handle: {__MODULE__, :all_workflows}
      }
    ]
  end

  @doc "The window the Export button opens."
  @spec export_window() :: String.t()
  def export_window, do: @export_window

  @doc "\"Export\": opens the export window."
  @spec export(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def export(socket, _params), do: Windows.open(socket, @export_window)

  @doc "\"All workflows\": goes to the Workflows page."
  @spec all_workflows(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def all_workflows(socket, _params), do: Phoenix.LiveView.push_navigate(socket, to: @workflows)
end
