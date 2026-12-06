# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Parts do
  @moduledoc """
  Automation's own parts of its Settings page (#31), on the `"dashboard:page_parts"` mishka_installer
  event, page `automation.settings`, slot `:section`: the Connections part
  (`MishkaAutomationWeb.Settings.Connections`) and the Limits part
  (`MishkaAutomationWeb.Settings.Limits`). Another extension adds its part the same way, and the
  page draws only the parts that are registered, in their `order`:

  | Order | Part | From |
  |---|---|---|
  | 20 | Connections | here |
  | 30 | Triggers | Track E |
  | 50 | Limits | here |

  A part is a LiveComponent given `id`, `part`, `record` (`%{site_id: id}`, nil on All sites) and
  `context` (`:actor`, `:site_id`, `:site_name`). The page hands the part it shows every message it
  hears that is not its own (a gervaz form's `{:form_dirty, ...}` and `{:form_saved, ...}`, a
  setting saved elsewhere) as `send_update(component, id: id, heard: message)`, and asks a
  question for it when the part sends `{:settings_ask, confirm, fun}` (`MishkaCmsCoreWeb.Live.Admin.Ask`,
  `fun` answers the page's socket), and opens or closes a window the part draws when it sends
  `{:settings_window, :open | :close, id}` (`MishkaCmsCoreWeb.Live.Admin.Windows`). Its `count` is
  called with the record.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 40}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.CountConnections
  alias MishkaAutomation.Settings.SiteLimits

  @page MishkaAutomation.Events.settings_page()

  @doc "The key of the page whose parts these are."
  @spec page() :: String.t()
  def page, do: @page

  @impl true
  def call(%{page: @page, kind: :section, parts: parts} = data) do
    connections = %{
      key: "connections",
      label: gettext_noop("Connections"),
      order: 20,
      icon: "key",
      component: MishkaAutomationWeb.Settings.Connections,
      count: {__MODULE__, :connection_count}
    }

    limits = %{
      key: "limits",
      label: gettext_noop("Limits"),
      order: 50,
      icon: "shield",
      component: MishkaAutomationWeb.Settings.Limits,
      count: {__MODULE__, :limit_count}
    }

    {:reply, %{data | parts: parts ++ [connections, limits]}}
  end

  def call(data), do: {:reply, data}

  @doc """
  How many connections the site keeps, read from memory
  (`MishkaAutomation.Resources.Changes.CountConnections`); none on All sites, where a connection
  has no place.
  """
  @spec connection_count(map()) :: non_neg_integer() | nil
  def connection_count(%{site_id: site_id}) when is_binary(site_id),
    do: CountConnections.read(site_id)

  def connection_count(_record), do: nil

  @doc "How many limits the site keeps, Automation's and every extension's."
  @spec limit_count(map()) :: non_neg_integer()
  def limit_count(%{site_id: site_id}), do: length(SiteLimits.rows(site_id))
  def limit_count(_record), do: length(SiteLimits.rows(nil))
end
