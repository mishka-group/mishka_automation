# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.Connect do
  @moduledoc """
  An agent the hub writes its Connect lines for (#188, the plan's section 5): its name, and the
  exact setup that adds one hub address to it, for each way in. One agent is this struct; the
  agents are the plugins of `"hub:connect"` (`MishkaAutomation.Events.hub_connect/0`), so an
  extension adds its own agent with no change here. Automation's own are Claude Code, Codex,
  OpenCode, Cursor and "Any client" (`MishkaAutomation.Hooks.HubConnect`).

      defmodule MyEditor.HubConnect do
        use MishkaInstaller.Event.Hook, event: "hub:connect", initial: %{priority: 50}

        @impl true
        def call(%{agents: agents} = data),
          do: {:reply, %{data | agents: agents ++ [%{key: "my_editor", label: "My editor", order: 60, lines: &lines/1}]}}

        defp lines(%{address: address, name: name}),
          do: [%{title: "Add it", sub: "In a terminal", text: "my-editor mcp add \#{name} \#{address}"}]
      end

  An agent's `lines` is a function of one `t:setup/0`:

    * `address`: the full address of one MCP (`https://<site>/mcp/shop`);
    * `name`: the name an agent keeps it under (`mishka-green-shop-orders`, `client_name/2`);
    * `way`: `:browser` (the person signs in through the browser, OAuth), `:key` (an access key
      made on the dashboard) or `:open` (an MCP open to anyone, #188 stage 7: no key, no sign-in,
      so no header and no login line);
    * `registration?`: whether the site lets agents register themselves ("Agents may register
      themselves", `MishkaAutomation.Hub.Settings.registration?/1`), which Cursor needs to sign in
      through the browser.

  No line ever holds the key itself: with `way: :key` it names the environment variable
  `MISHKA_MCP_KEY` (`key_variable/0`), and `lines/2` puts the block that sets it before the agent's own
  (`key_line/0`), so a key lands in no shell history, file or screenshot.

  It answers the blocks to show, each `%{title:, sub:, text:}` and, for a block that is a note
  rather than lines to copy, `note: true`. `lines/2` builds one agent's; `agents/0` asks the
  plugins, in their `order`. No query.
  """

  use GuardedStruct
  use Gettext, backend: MishkaCmsCore.Gettext

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaCmsCore.Runtime.States.SiteState
  alias MishkaInstaller.Event.Hook

  @variable "MISHKA_MCP_KEY"

  # The most letters of the site in a suggested name: an agent writes the name before each tool's.
  @site_letters 20

  @typedoc "What one agent's lines are written from, see the moduledoc."
  @type setup :: %{
          required(:address) => String.t(),
          required(:name) => String.t(),
          required(:way) => :browser | :key | :open,
          optional(:registration?) => boolean()
        }

  guardedstruct authorized_fields: true do
    field :key, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z0-9_]+$)"

    field :label, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, max_len=40)"

    field :order, integer(), default: 50, derives: "validate(integer)"
    field :lines, function(), enforce: true, derives: "validate(function)"
  end

  @doc "The environment variable every line reads the key from."
  @spec key_variable() :: String.t()
  def key_variable, do: @variable

  @doc """
  The line that sets the key in a terminal: `read` waits for it, shows nothing, and the shell's history
  keeps the line alone.
  """
  @spec key_line() :: String.t()
  def key_line, do: "read -rs #{@variable} && export #{@variable}"

  @doc "What a person does with `key_line/0`."
  @spec key_note() :: String.t()
  def key_note,
    do:
      gettext(
        "Run this, paste the key and press Enter: nothing shows while you paste, and the shell keeps no history of it. Only this terminal knows the key, so stay in it for the next steps."
      )

  @doc """
  Every agent the plugins of `"hub:connect"` declare, in their `order`, then by label; an entry
  that does not build is dropped with one warning, and a repeated key keeps the first.
  """
  @spec agents() :: [t()]
  def agents do
    MishkaAutomation.Events.hub_connect()
    |> Hook.call(%{agents: []})
    |> listed()
    |> Enum.flat_map(&built/1)
    |> Enum.uniq_by(& &1.key)
    |> Enum.sort_by(&{&1.order, &1.label})
  end

  @doc "The agent of `key` among `agents/0`, else the first one; nil with no agent at all."
  @spec agent([t()], String.t() | nil) :: t() | nil
  def agent(agents, key), do: Enum.find(agents, &(&1.key == key)) || List.first(agents)

  @doc """
  The blocks `agent` shows for `setup` (see the moduledoc). An agent whose function fails or
  answers no list shows none, with one warning.
  """
  @spec lines(t(), setup()) :: [map()]
  def lines(%__MODULE__{lines: lines, key: key}, setup) do
    case lines.(Map.merge(%{registration?: true}, setup)) do
      blocks when is_list(blocks) ->
        blocks
        |> Enum.filter(&(is_map(&1) and is_binary(&1[:text])))
        |> keyed(setup)

      _other ->
        Logger.warning("[MishkaAutomation.Hub] the hub:connect agent #{key} answered no lines")

        []
    end
  end

  # The key first, for every agent of every plugin.
  defp keyed([_one | _more] = blocks, %{way: :key}),
    do: [
      %{title: gettext("Set the key in a terminal"), sub: key_note(), text: key_line()} | blocks
    ]

  defp keyed(blocks, _setup), do: blocks

  @doc """
  The name an agent keeps the MCP at `path` of `site_id` under: `mishka-<site>-<path>`, so an agent
  that uses two sites keeps both (`mishka-green-shop-all` for the MCP `all` of "Green shop"). The
  site's part is its name in small letters and digits, whole words while they fit in
  #{@site_letters}. With no site it is the master site's, as the address is
  (`MishkaAutomation.Hub.Page.Facts.origin/1`), and a site that is not known has no part. From the
  sites in memory, no query.
  """
  @spec client_name(String.t() | nil, String.t()) :: String.t()
  def client_name(site_id, path) do
    ["mishka", site_word(site_of(site_id)), path] |> Enum.reject(&is_nil/1) |> Enum.join("-")
  end

  defp site_of(nil), do: SiteState.get_by_master()
  defp site_of(site_id), do: SiteState.get(site_id)

  # A site's name always holds Latin letters or digits (`MishkaCmsCore.Runtime.Site`).
  defp site_word({:ok, %{name: name}}) when is_binary(name) do
    case MishkaSlug.slugify(name,
           locales: ["en"],
           keep: [],
           digits: :ascii,
           max_length: @site_letters
         ) do
      {:ok, slug} -> slug
      {:error, _no_latin} -> nil
    end
  end

  defp site_word(_unknown), do: nil

  @doc "The header value a line sends, the key as the agent reads it from its environment (`variable`)."
  @spec bearer(String.t()) :: String.t()
  def bearer(variable), do: "Bearer " <> variable

  @doc """
  A JSON object of `pairs` (`[{key, value}]`, a value a string or another list of pairs), keys in
  the order given, two spaces an indent: the config blocks agents read.
  """
  @spec json([{String.t(), String.t() | boolean() | list()}], non_neg_integer()) :: String.t()
  def json(pairs, depth \\ 0) do
    inner = String.duplicate("  ", depth + 1)
    outer = String.duplicate("  ", depth)

    body =
      Enum.map_join(pairs, ",\n", fn {key, value} ->
        inner <> JSON.encode!(key) <> ": " <> json_value(value, depth + 1)
      end)

    "{\n" <> body <> "\n" <> outer <> "}"
  end

  defp json_value(value, depth) when is_list(value), do: json(value, depth)
  defp json_value(value, _depth), do: JSON.encode!(value)

  defp listed(%{agents: agents}) when is_list(agents), do: Enum.filter(agents, &is_map/1)
  defp listed(_data), do: []

  defp built(map) do
    case builder(map) do
      {:ok, agent} ->
        [agent]

      {:error, errors} ->
        Logger.warning(
          "[MishkaAutomation.Hub] the hub:connect agent #{inspect(map[:key])} was dropped: #{Raised.kinds(errors)}"
        )

        []
    end
  end
end
