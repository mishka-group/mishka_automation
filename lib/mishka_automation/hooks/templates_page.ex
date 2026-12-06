# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TemplatesPage do
  @moduledoc """
  The Templates page's (#34) own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.templates` like any other
  extension's:

    * `:header_action`: `start_empty` (20), "Start empty", which opens the shared "New workflow"
      form. "Describe what you want" (10) is the assistant's and is not registered until the AI
      stage (`MishkaAutomation.Settings.Features.on?(:assistant)`).
    * `:setup_step`: none of its own. Another extension's part is drawn in the setup panel under
      the body of the step its `area` names (`"pick"`, `"connect"`, `"fill"` or `"try"`; `"pick"`
      when empty), given the chosen template (`MishkaAutomation.Template.Page.Entry`) as `record`.

  The context of every part is `%{actor:, site_id:}`.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  @page MishkaAutomation.Events.templates_page()

  @impl true
  def call(%{page: @page, kind: kind, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ own_parts(kind)}}

  def call(data), do: {:reply, data}

  defp own_parts(:header_action), do: header_actions()
  defp own_parts(_kind), do: []

  @doc "The page's own buttons in its head."
  @spec header_actions() :: [map()]
  def header_actions do
    [
      %{
        key: "start_empty",
        label: gettext_noop("Start empty"),
        order: 20,
        icon: "plus",
        handle: {__MODULE__, :start_empty}
      }
    ]
  end

  @doc ~s("Start empty": the shared "New workflow" form of the Workflows page.)
  @spec start_empty(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def start_empty(socket, _params),
    do: Phoenix.LiveView.push_navigate(socket, to: "/admin/dashboard/automation/workflows?new=1")
end
