# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.StepTypePage do
  @moduledoc """
  The One step type page's (#63) own parts, registered on `"dashboard:page_parts"`
  (`MishkaCmsCoreWeb.Live.Admin.PageParts`) for the page `automation.step_type` like any other
  extension's, so a step type's plugin adds a tab, a fact or a button the same way:

    * `:tab`: `overview` (10), `form` (20, counted by its fields), `used` (30, counted by the
      workflows that hold it), `runs` (35, the latest steps of the type the site's runs made) and
      `hooks` (40). Each is a LiveComponent given the
      `MishkaAutomation.StepType.Page.Record` as `record`;
    * `:header_action`: `try` (10), `turn_off` or `turn_on` (20) for a holder of the library area,
      and `new_workflow` (30). A missing step type has none of them;
    * `:fact`: none of its own; a fact another extension adds is a row of "What it is" on the
      Overview, drawn with `render` and given the record.

  The context of every part is `%{actor:, site_id:, record:}`.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomationWeb.StepType.{Actions, Tabs}
  alias MishkaCmsCore.Accounts.Checks.AccessPermissions

  @page MishkaAutomation.Events.step_type_page()
  @library ["admin:dashboard:automation:library", "admin:api:automation:library"]

  @impl true
  def call(%{page: @page, kind: :tab, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ tabs()}}

  def call(%{page: @page, kind: :header_action, parts: parts} = data),
    do: {:reply, %{data | parts: parts ++ header_actions()}}

  def call(data), do: {:reply, data}

  @doc "The page's own tabs, in the shape `PageParts.Part` takes."
  @spec tabs() :: [map()]
  def tabs do
    [
      %{key: "overview", label: gettext_noop("Overview"), order: 10, component: Tabs.Overview},
      %{
        key: "form",
        label: gettext_noop("Its form"),
        order: 20,
        component: Tabs.Form,
        count: {__MODULE__, :field_count}
      },
      %{
        key: "used",
        label: gettext_noop("Used by"),
        order: 30,
        component: Tabs.UsedBy,
        count: {__MODULE__, :used_count}
      },
      %{key: "runs", label: gettext_noop("Recent runs"), order: 35, component: Tabs.Runs},
      %{key: "hooks", label: gettext_noop("Hooks"), order: 40, component: Tabs.Hooks}
    ]
  end

  @doc "The page's own buttons in its head."
  @spec header_actions() :: [map()]
  def header_actions do
    [
      %{
        key: "try",
        label: gettext_noop("Try its form"),
        order: 10,
        icon: "edit",
        shown?: {__MODULE__, :installed?},
        handle: {Actions, :open_try}
      },
      %{
        key: "turn_off",
        label: gettext_noop("Turn it off"),
        order: 20,
        icon: "stop",
        tone: :danger,
        permissions: @library,
        shown?: {__MODULE__, :on?},
        handle: {Actions, :ask_off}
      },
      %{
        key: "turn_on",
        label: gettext_noop("Turn it on"),
        order: 20,
        icon: "play",
        permissions: @library,
        shown?: {__MODULE__, :off?},
        handle: {Actions, :turn_on}
      },
      %{
        key: "new_workflow",
        label: gettext_noop("Use it in a new workflow"),
        order: 30,
        icon: "plus",
        shown?: {__MODULE__, :installed?},
        handle: {Actions, :new_workflow}
      }
    ]
  end

  @doc "The Its form tab's count: the fields of its settings form, none when it has none."
  @spec field_count(map()) :: pos_integer() | nil
  def field_count(%{fields: [_ | _] = fields}), do: length(fields)
  def field_count(_record), do: nil

  @doc "The Used by tab's count: the workflows of the site that hold it."
  @spec used_count(map()) :: pos_integer() | nil
  def used_count(%{used_by: count}) when is_integer(count) and count > 0, do: count
  def used_count(_record), do: nil

  @doc "Whether the page's step type is installed (a missing one has no buttons)."
  @spec installed?(map()) :: boolean()
  def installed?(%{record: %{missing?: false}}), do: true
  def installed?(_context), do: false

  @doc "Whether it is installed and on, on a site: it can be turned off."
  @spec on?(map()) :: boolean()
  def on?(%{record: %{missing?: false, off?: false, site_id: site}}) when is_binary(site),
    do: true

  def on?(_context), do: false

  @doc "Whether it is installed and off on the site by its own switch, not with its plugin: it can be turned on."
  @spec off?(map()) :: boolean()
  def off?(%{record: %{missing?: false, off?: true, plugin_off: nil}}), do: true
  def off?(_context), do: false

  @doc "Whether `actor` may turn a step type off or on: the library area."
  @spec switcher?(map() | nil) :: boolean()
  def switcher?(actor), do: AccessPermissions.match?(actor, %{}, permissions: @library)
end
