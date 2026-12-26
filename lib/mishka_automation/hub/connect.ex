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
    * `name`: the name an agent keeps it under (`mishka-shop`);
    * `way`: `:browser` (the person signs in through the browser, OAuth), `:key` (an access key
      made on the dashboard) or `:open` (an MCP open to anyone, #188 stage 7: no key, no sign-in,
      so no header and no login line);
    * `token`: the real key, only in the drawer that shows a new key once; nil everywhere else,
      where a line names the environment variable `MISHKA_MCP_KEY` instead (`key_variable/0`);
    * `registration?`: whether the site lets agents register themselves ("Agents may register
      themselves", `MishkaAutomation.Hub.Settings.registration?/1`), which Cursor needs to sign in
      through the browser.

  It answers the blocks to show, each `%{title:, sub:, text:}` and, for a block that is a note
  rather than lines to copy, `note: true`. `lines/2` builds one agent's; `agents/0` asks the
  plugins, in their `order`. No query.
  """

  use GuardedStruct

  require Logger

  alias MishkaAutomation.Hub.Error.Raised
  alias MishkaInstaller.Event.Hook

  @variable "MISHKA_MCP_KEY"

  @typedoc "What one agent's lines are written from, see the moduledoc."
  @type setup :: %{
          required(:address) => String.t(),
          required(:name) => String.t(),
          required(:way) => :browser | :key | :open,
          optional(:token) => String.t() | nil,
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

  @doc "The environment variable every line but the shown-once drawer's reads the key from."
  @spec key_variable() :: String.t()
  def key_variable, do: @variable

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
    case lines.(Map.merge(%{token: nil, registration?: true}, setup)) do
      blocks when is_list(blocks) ->
        Enum.filter(blocks, &(is_map(&1) and is_binary(&1[:text])))

      _other ->
        Logger.warning("[MishkaAutomation.Hub] the hub:connect agent #{key} answered no lines")

        []
    end
  end

  @doc """
  The name an agent keeps the MCP at `path` under: `mishka-<path>` (`mishka-all`, `mishka-shop`).
  """
  @spec client_name(String.t()) :: String.t()
  def client_name(path), do: "mishka-" <> path

  @doc "The header value a line sends: the real key in the shown-once drawer, else `variable`."
  @spec bearer(String.t() | nil, String.t()) :: String.t()
  def bearer(token, _variable) when is_binary(token), do: "Bearer " <> token
  def bearer(nil, variable), do: "Bearer " <> variable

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
