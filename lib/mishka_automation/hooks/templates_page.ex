# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TemplatesPage do
  @moduledoc """
  The Templates page's (#34) own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.templates` like any other
  extension's:

    * `:header_action`: `describe` (10), "Describe what you want", and `start_empty` (20), "Start
      empty", which open the shared "New workflow" form. "Describe what you want" is the AI
      assistant's (#19): until it exists it opens the same form, and its `tone: :sample` draws the
      "Sample" chip on it, as on the other AI parts not built yet.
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
        key: "describe",
        label: gettext_noop("Describe what you want"),
        order: 10,
        icon: "spark",
        tone: :sample,
        handle: {__MODULE__, :describe}
      },
      %{
        key: "start_empty",
        label: gettext_noop("Start empty"),
        order: 20,
        icon: "plus",
        handle: {__MODULE__, :start_empty}
      }
    ]
  end

  @doc ~s("Describe what you want": for now the shared "New workflow" form, as "Start empty".)
  # TODO: open the assistant that drafts a workflow from a description once the assistant exists
  @spec describe(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def describe(socket, params), do: start_empty(socket, params)

  @doc ~s("Start empty": the shared "New workflow" form of the Workflows page, which opens on "From a template".)
  @spec start_empty(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def start_empty(socket, _params),
    do:
      Phoenix.LiveView.push_navigate(socket,
        to: "/admin/dashboard/automation/workflows?new=1"
      )
end
