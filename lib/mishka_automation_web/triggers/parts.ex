# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Triggers.Parts do
  @moduledoc """
  The triggers' parts of two pages, on the `"dashboard:page_parts"` mishka_installer event:

  | Page | Slot | Key | Order | Component |
  |---|---|---|---|---|
  | `automation.workflow` (One workflow, #56) | `:tab` | `triggers` | 40 | `MishkaAutomationWeb.Triggers.Tab` |
  | `automation.settings` (Settings, #31) | `:section` | `triggers` | 30 | `MishkaAutomationWeb.Triggers.SettingsPart` |

  The tab's number is the workflow's triggers with the always-on By hand (`shown_trigger_count`), the section's the trigger kinds
  installed. Both pages hand the shown part every message they do not handle themselves as
  `send_update(component, id: id, heard: message)`: the part's gervaz form's `{:form_saved, ...}`,
  an Undo pressed in a toast, a trigger or a signal broadcast.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 45}
  use Gettext, backend: MishkaCmsCore.Gettext

  @workflow_page MishkaAutomation.Events.workflow_page()
  @settings_page MishkaAutomation.Events.settings_page()

  @impl true
  def call(%{page: @workflow_page, kind: :tab, parts: parts} = data) do
    tab = %{
      key: "triggers",
      label: gettext_noop("Triggers"),
      order: 40,
      icon: "bolt",
      component: MishkaAutomationWeb.Triggers.Tab,
      count: {__MODULE__, :trigger_count},
      loads: [:shown_trigger_count]
    }

    {:reply, %{data | parts: parts ++ [tab]}}
  end

  def call(%{page: @settings_page, kind: :section, parts: parts} = data) do
    section = %{
      key: "triggers",
      label: gettext_noop("Triggers"),
      order: 30,
      icon: "bolt",
      component: MishkaAutomationWeb.Triggers.SettingsPart,
      count: {__MODULE__, :kind_count}
    }

    {:reply, %{data | parts: parts ++ [section]}}
  end

  def call(data), do: {:reply, data}

  @doc """
  The Triggers tab's number (`shown_trigger_count`): its triggers, with the always-on By hand
  counted when none of them is By hand; read when the page did not load it.
  """
  @spec trigger_count(map()) :: non_neg_integer()
  def trigger_count(%{shown_trigger_count: count}) when is_integer(count), do: count

  def trigger_count(%MishkaAutomation.Workflow{} = workflow) do
    case Ash.load(workflow, :shown_trigger_count, authorize?: false, tenant: workflow.site_id) do
      {:ok, %{shown_trigger_count: count}} -> count
      _unread -> 0
    end
  end

  def trigger_count(_record), do: 0

  @doc "How many kinds of trigger the Triggers part shows (`MishkaAutomationWeb.Triggers.Words.kinds/0`)."
  @spec kind_count(map()) :: non_neg_integer()
  def kind_count(_record), do: length(MishkaAutomationWeb.Triggers.Words.kinds())
end
