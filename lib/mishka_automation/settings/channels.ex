# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Settings.Channels do
  @moduledoc """
  The chat platforms of a site, where bot teams listen and answer, as the Settings page's Chat
  channels part (#31), its menu count and the connections' Kind cell show them. Automation brings
  none of its own: each platform is one plugin on the installer event `"automation:channels"`
  (`event/0`), read from mishka_installer's registry of the event's hooks each time (`all/0`), the
  same registry every Automation plugin is read from (`MishkaAutomation.Plugins`). A plugin
  removed is gone from the part at once; with none installed the part says so and names no
  platform.

  Besides the plugins' platforms, a site has the channels its admin made without code
  (`MishkaAutomation.Channel`), which Automation's own provider on the same event adds when the
  event names a site (`all/1`, `MishkaAutomation.Hooks.CustomChannels`), each `custom: true`.

  ## A plugin's platform

  The event is run with `%{channel: nil, channels: [], site_id: site_id}` (`site_id` nil when no
  site is named); the hook adds its platform to `channels`, one map with these keys
  (`MishkaAutomation.Settings.Channels.Channel`):

    * `key` - unique, starting with the plugin's package and a dot (`"my_chat.room"`), so the
      part opens the plugin's page (`plugin` when it is not that package);
    * `label` - the platform's name, translated by the plugin;
    * `icon` - a glyph of the admin's icons (`"chat"` when left out);
    * `connection_kind` - how its account signs in, a key of the `:connection_kinds` plugin kind
      (`"bearer"`, `"webhook_secret"`, …);
    * `connection` - the name of the site's connection that is its account: the part says
      "Connected" once a connection of that name is there, and the connections table calls it a
      chat channel (or an OAuth app, `service: :oauth_app`);
    * `summary` - one line on what it hears;
    * `account` and `page` - only for a chat account the site connected
      (`MishkaAutomation.Hooks.ChatAccounts`): its state, and the page it opens;
    * `custom` - true only for a channel a site admin made (`MishkaAutomation.Hooks.CustomChannels`).

  ```elixir
  defmodule MyChat.AutomationChannel do
    use MishkaInstaller.Event.Hook, event: "automation:channels"

    @impl true
    def call(%{channel: nil, channels: channels} = state) do
      channel = %{
        key: "my_chat.room",
        label: "My chat",
        icon: "chat",
        connection_kind: "bearer",
        connection: "My chat bot",
        summary: "Mentions and direct messages"
      }

      {:reply, %{state | channels: channels ++ [channel]}}
    end

    def call(state), do: {:reply, state}
  end
  ```

  A platform that does not build (no key, no label) is dropped with one log line, and when two
  have one key the first one wins.
  """

  require Logger

  alias MishkaAutomation.Hub.Error.Raised

  @event MishkaAutomation.Events.channels()

  defmodule Channel do
    @moduledoc "One chat platform a plugin adds: see `MishkaAutomation.Settings.Channels`."
    use GuardedStruct

    guardedstruct do
      field(:key, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:label, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:icon, String.t(), default: "chat", derives: "validate(string, not_empty)")
      field(:connection_kind, String.t(), enforce: true, derives: "validate(string, not_empty)")
      field(:connection, String.t(), derives: "validate(string, not_empty)")
      field(:summary, String.t(), derives: "validate(string)")
      field(:plugin, String.t(), derives: "validate(string, not_empty)")
      field(:service, atom(), default: :chat, derives: "validate(enum=Atom[chat::oauth_app])")
      field(:page, String.t(), derives: "validate(string, not_empty)")

      field(:account, atom(), derives: "validate(enum=Atom[connected::paused::failing])")

      field(:custom, boolean(), default: false, derives: "validate(boolean)")
    end
  end

  @doc "The installer event a plugin adds its platform on."
  @spec event() :: String.t()
  def event, do: @event

  @doc """
  Every platform the installed plugins add, in the order of their hooks, each a `Channel` whose
  `plugin` is its package (the key before its first dot) unless the plugin named it, and with a
  site `site_id` its connected chat accounts and the channels its admin made too (`custom: true`).
  One run of the event: no query without a site, two with it, one for the accounts and one for the
  channels, however many there are.
  """
  @spec all(String.t() | nil) :: [Channel.t()]
  def all(site_id \\ nil) do
    case MishkaInstaller.Event.Hook.call(@event, %{channel: nil, channels: [], site_id: site_id}) do
      %{channels: channels} when is_list(channels) ->
        channels |> Enum.flat_map(&built/1) |> Enum.uniq_by(& &1.key)

      _nothing ->
        []
    end
  end

  @doc """
  The channels the admin of the site `site_id` made, as `{name, key}`, by name, for a picker of a
  step or a trigger: those `actor` may read, one read. None without a site.
  """
  @spec options(String.t() | nil, map() | nil) :: [{String.t(), String.t()}]
  def options(site_id, actor) when is_binary(site_id) do
    MishkaAutomation.Channel
    |> Ash.Query.select([:id, :name, :slug])
    |> Ash.Query.sort(name: :asc, id: :asc)
    |> Ash.read(tenant: site_id, actor: actor, page: false)
    |> case do
      {:ok, channels} ->
        Enum.map(channels, &{to_string(&1.name), MishkaAutomation.Channel.key(&1)})

      {:error, _not_allowed} ->
        []
    end
  end

  def options(_site_id, _actor), do: []

  @doc "The platform of `channels` whose account is the connection named `name`, or nil."
  @spec of_connection([Channel.t()], String.t()) :: Channel.t() | nil
  def of_connection(channels, name), do: Enum.find(channels, &(&1.connection == name))

  defp built(channel) do
    entry = if is_struct(channel), do: Map.from_struct(channel), else: channel

    case is_map(entry) && Channel.builder(entry) do
      {:ok, %{custom: true} = built} ->
        [built]

      {:ok, %{page: page} = built} when is_binary(page) ->
        [built]

      {:ok, built} ->
        [%{built | plugin: built.plugin || package(built.key)}]

      _malformed ->
        Logger.warning("dropped a malformed chat platform: #{Raised.entry(channel)}")
        []
    end
  end

  defp package(key) do
    case String.split(key, ".", parts: 2) do
      [package, _rest] -> package
      [_no_dot] -> nil
    end
  end
end
