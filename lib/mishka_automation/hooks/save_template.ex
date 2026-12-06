# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.SaveTemplate do
  @moduledoc """
  "Save as a template" on One workflow (#56, #34), registered on `"dashboard:page_parts"` for the page
  `automation.workflow` like any other extension's parts:

    * `:menu_item` `save_template` (50, in "More actions"), which opens the window;
    * `:banner` `save_template`, the window itself (`MishkaAutomationWeb.Template.SaveWindow`),
      which draws nothing until it is opened.

  Both are shown to a person who may change the workflow's draft (an editor of its project, a
  holder of all of Automation, a master). The template it saves shows on the Templates page
  under "Saved here".
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 20}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.Template.SaveWindow
  alias MishkaAutomationWeb.Templates.WorkflowParts
  alias MishkaCmsCoreWeb.Live.Admin.Windows

  @page MishkaAutomation.Events.workflow_page()

  @impl true
  def call(%{page: @page, kind: :menu_item, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [menu_item()]}}

  def call(%{page: @page, kind: :banner, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ [window()]}}

  def call(data), do: {:reply, data}

  @doc ~s(The "More actions" entry.)
  @spec menu_item() :: map()
  def menu_item do
    %{
      key: "save_template",
      label: gettext_noop("Save as a template"),
      order: 50,
      icon: "copy",
      shown?: {__MODULE__, :editor?},
      handle: {__MODULE__, :open}
    }
  end

  @doc "The window, drawn with the page's banners."
  @spec window() :: map()
  def window do
    %{
      key: "save_template",
      label: gettext_noop("Save as a template"),
      order: 90,
      shown?: {__MODULE__, :editor?},
      component: SaveWindow
    }
  end

  @doc "Whether the context's person may change the workflow: an editor of its project."
  @spec editor?(map()) :: boolean()
  def editor?(%{record: workflow, actor: actor}), do: WorkflowParts.may?(workflow, actor, :editor)
  def editor?(_context), do: false

  @doc "Opens the window."
  @spec open(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def open(socket, _params), do: Windows.open(socket, SaveWindow.window())
end
