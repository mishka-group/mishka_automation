# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.TemplatesPage do
  @moduledoc """
  The Templates page's (#34) own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.templates` like any other
  extension's:

    * `:header_action`: `describe` (10), "Describe what you want", and `start_empty` (20), "Start
      empty", which open the shared "New workflow" form on their answer to "How do you want to
      start?". The first is there where something drafts from a person's words
      (`MishkaAutomation.Drafter`), and for a master who has picked no site.
    * `:setup_step`: none of its own. Another extension's part is drawn in the setup panel under
      the body of the step its `area` names (`"pick"`, `"connect"`, `"fill"` or `"try"`; `"pick"`
      when empty), given the chosen template (`MishkaAutomation.Template.Page.Entry`) as `record`.

  The context of every part is `%{actor:, site_id:}`.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Drafter

  @page MishkaAutomation.Events.templates_page()

  @impl true
  def call(%{page: @page, kind: kind, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ own_parts(kind, data[:context][:site_id])}}

  def call(data), do: {:reply, data}

  defp own_parts(:header_action, site_id) do
    case is_binary(site_id) and Drafter.on(site_id) == nil do
      true -> Enum.reject(header_actions(), &(&1.key == "describe"))
      false -> header_actions()
    end
  end

  defp own_parts(_kind, _site_id), do: []

  @doc "The page's own buttons in its head."
  @spec header_actions() :: [map()]
  def header_actions do
    [
      %{
        key: "describe",
        label: gettext_noop("Describe what you want"),
        order: 10,
        icon: "spark",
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

  @doc ~s("Describe what you want": the shared "New workflow" form of the Workflows page, opened on "Describe it".)
  @spec describe(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def describe(socket, _params), do: new_workflow(socket, "describe")

  @doc ~s("Start empty": the shared "New workflow" form of the Workflows page, opened on "Start empty".)
  @spec start_empty(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def start_empty(socket, _params), do: new_workflow(socket, "empty")

  defp new_workflow(socket, start),
    do:
      Phoenix.LiveView.push_navigate(socket,
        to: "/admin/dashboard/automation/workflows?new=" <> start
      )
end
