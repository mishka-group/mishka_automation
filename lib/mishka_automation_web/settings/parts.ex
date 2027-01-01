# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomationWeb.Settings.Parts do
  @moduledoc """
  Automation's own parts of its Settings page (#31), on the `"dashboard:page_parts"` mishka_installer
  event, page `automation.settings`, slot `:section`. Another extension adds its part the same way,
  and the page draws only the parts that are registered, in their `order`:

  | Order | Part | Module |
  |---|---|---|
  | 10 | Models and providers | `MishkaAutomationWeb.Settings.Models` |
  | 20 | Connections | `MishkaAutomationWeb.Settings.Connections` |
  | 30 | Triggers | `MishkaAutomationWeb.Triggers.Parts` registers it |
  | 40 | Chat channels | `MishkaAutomationWeb.Settings.Channels` |
  | 50 | Limits | `MishkaAutomationWeb.Settings.Limits` |
  | 52 | Memory runs | `MishkaAutomationWeb.Settings.Memory` |
  | 55 | Script languages | `MishkaAutomationWeb.Settings.Scripts` |
  | 57 | MCPs without sign-in | `MishkaAutomationWeb.Settings.OpenMcps` |
  | 58 | Knowledge | `MishkaAutomationWeb.Settings.Knowledge` |
  | 60 | Plugins | `MishkaAutomationWeb.Settings.Plugins` |
  | 70 | Step pipeline | `MishkaAutomationWeb.Settings.Pipeline` |
  | 80 | Who may use it | `MishkaAutomationWeb.Settings.Roles` |

  A part is a LiveComponent given `id`, `part`, `record` (`%{site_id: id, actor: user}`, the id nil on
  All sites) and
  `context` (`:actor`, `:site_id`, `:site_name`). The page hands the part it shows every message it
  hears that is not its own (a gervaz form's `{:form_dirty, ...}` and `{:form_saved, ...}`, a
  setting saved elsewhere) as `send_update(component, id: id, heard: message)`, and asks a
  question for it when the part sends `{:settings_ask, confirm, fun}` (`MishkaCmsCoreWeb.Live.Admin.Ask`,
  `fun` answers the page's socket), or `{:settings_ask, confirm, event, params}` when it asks for a
  reason (the page's `event` hands the answer back to the part), and opens or closes a window the part draws when it sends
  `{:settings_window, :open | :close, id}` (`MishkaCmsCoreWeb.Live.Admin.Windows`). Its `count` is
  called with the record.
  """

  use MishkaInstaller.Event.Hook, event: "dashboard:page_parts", initial: %{priority: 40}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Resources.Changes.CountConnections
  alias MishkaAutomation.Settings.{Installed, Pipeline, SiteLimits}
  alias MishkaAutomationWeb.Settings
  alias MishkaCmsCore.Localized

  @page MishkaAutomation.Events.settings_page()

  @doc "The key of the page whose parts these are."
  @spec page() :: String.t()
  def page, do: @page

  @impl true
  def call(%{page: @page, kind: :section, parts: parts} = data) do
    own = [
      part(
        "models",
        gettext_noop("Models and providers"),
        10,
        "spark",
        Settings.Models,
        :provider_count
      ),
      part(
        "connections",
        gettext_noop("Connections"),
        20,
        "key",
        Settings.Connections,
        :connection_count
      ),
      part(
        "channels",
        gettext_noop("Chat channels"),
        40,
        "chat",
        Settings.Channels,
        :channel_count
      ),
      part("limits", gettext_noop("Limits"), 50, "shield", Settings.Limits, :limit_count),
      part("memory", gettext_noop("Memory runs"), 52, "bolt", Settings.Memory, :memory_count),
      part(
        "scripts",
        gettext_noop("Script languages"),
        55,
        "code",
        Settings.Scripts,
        :script_count
      ),
      part(
        "hub_open",
        gettext_noop("MCPs without sign-in"),
        57,
        "globe",
        Settings.OpenMcps,
        :hub_open_count
      ),
      part(
        "knowledge",
        gettext_noop("Knowledge"),
        58,
        "book",
        Settings.Knowledge,
        :knowledge_count
      ),
      part("plugins", gettext_noop("Plugins"), 60, "plug", Settings.Plugins, :plugin_count),
      part("pipeline", gettext_noop("Step pipeline"), 70, "flow", Settings.Pipeline, :hook_count),
      part("who", gettext_noop("Who may use it"), 80, "users", Settings.Roles, :role_count)
    ]

    {:reply, %{data | parts: parts ++ own}}
  end

  def call(data), do: {:reply, data}

  defp part(key, label, order, icon, component, count) do
    %{
      key: key,
      label: label,
      order: order,
      icon: icon,
      component: component,
      count: {__MODULE__, count}
    }
  end

  @doc "Whether memory runs are on for the site (1 or 0); on All sites, how many sites may."
  @spec memory_count(map()) :: non_neg_integer()
  def memory_count(record), do: Settings.Memory.count(record)

  @doc "Whether the site searches by meaning (1 or 0): its live embedding space."
  @spec knowledge_count(map()) :: non_neg_integer()
  def knowledge_count(record), do: Settings.Knowledge.count(record)

  @doc "Whether the site may have MCPs without sign-in (1 or 0); on All sites, how many sites may."
  @spec hub_open_count(map()) :: non_neg_integer()
  def hub_open_count(record), do: Settings.OpenMcps.count(record)

  @doc "How many script languages the site may write (every language on All sites)."
  @spec script_count(map()) :: non_neg_integer()
  def script_count(record), do: Settings.Scripts.count(record)

  @doc "How many model providers of the site are connected and on; none on All sites."
  @spec provider_count(map()) :: non_neg_integer()
  def provider_count(record),
    do: MishkaAutomation.Settings.Providers.connected_count(record[:site_id])

  @doc """
  How many chat platforms the installed plugins add and channels the site made
  (`MishkaAutomation.Settings.Channels.all/1`); on All sites every site's channels, counted in one
  query. Nil for none, so the menu shows no number.
  """
  @spec channel_count(map()) :: pos_integer() | nil
  def channel_count(record), do: record |> channels() |> shown()

  defp shown(0), do: nil
  defp shown(count), do: count

  defp channels(%{site_id: nil, actor: actor}) do
    MishkaAutomation.Channel
    |> Ash.Query.for_read(:master_read, %{}, actor: actor)
    |> Ash.count()
    |> case do
      {:ok, count} -> count + length(MishkaAutomation.Settings.Channels.all())
      {:error, _refused} -> length(MishkaAutomation.Settings.Channels.all())
    end
  end

  defp channels(record), do: length(MishkaAutomation.Settings.Channels.all(record[:site_id]))

  @doc "How many plugins are on for the site, of how many, as `on/total`."
  @spec plugin_count(map()) :: String.t()
  def plugin_count(record) do
    plugins = Installed.list(record[:site_id])
    on = Enum.count(plugins, &Installed.on?(&1, record[:site_id]))
    "#{Localized.number(on)}/#{Localized.number(length(plugins))}"
  end

  @doc "How many hooks a step passes through."
  @spec hook_count(map()) :: non_neg_integer()
  def hook_count(record) do
    record[:site_id]
    |> Pipeline.hooks()
    |> Map.values()
    |> Enum.sum_by(&length/1)
  end

  @doc "How many project roles there are."
  @spec role_count(map()) :: non_neg_integer()
  def role_count(_record), do: 5

  @doc """
  How many connections the site keeps, read from memory
  (`MishkaAutomation.Resources.Changes.CountConnections`). On All sites, where the part lists every
  site's connections, the master (`:actor` of the record) counts them all in one read.
  """
  @spec connection_count(map()) :: non_neg_integer() | nil
  def connection_count(%{site_id: site_id}) when is_binary(site_id),
    do: CountConnections.read(site_id)

  def connection_count(%{actor: actor}) when not is_nil(actor),
    do: CountConnections.read_all(actor)

  def connection_count(_record), do: nil

  @doc "How many limits the site keeps, Automation's and every extension's."
  @spec limit_count(map()) :: non_neg_integer()
  def limit_count(%{site_id: site_id}), do: length(SiteLimits.rows(site_id))
  def limit_count(_record), do: length(SiteLimits.rows(nil))
end
