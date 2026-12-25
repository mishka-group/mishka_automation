# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubConnect do
  @moduledoc """
  Automation's own agents on `"hub:connect"` (`MishkaAutomation.Hub.Connect`, #188): Claude Code
  (10), Codex (20), OpenCode (30), Cursor (40) and Any client (90), each with the exact setup of
  one hub address, for a person who signs in through the browser and for an access key. The
  formats were read from each product's own docs on 2026-12-13 (the plan comment on #169,
  section 5), and checked again the same day: <https://code.claude.com/docs/en/mcp>,
  <https://developers.openai.com/codex/mcp>, <https://opencode.ai/docs/mcp-servers/> with its
  schema <https://opencode.ai/config.json>, and <https://cursor.com/docs/context/mcp>:

    * Claude Code: `claude mcp add --transport http`, `--header` for a key, then `/mcp` or
      `claude mcp login` to sign in; a project's `.mcp.json` block with `${MISHKA_MCP_KEY}`.
    * Codex: `~/.codex/config.toml` with `bearer_token_env_var` (Codex takes no literal token),
      or `codex mcp add --url` then `codex mcp login`.
    * OpenCode: `opencode.json` under `mcp.servers`, a `remote` server with `"oauth": false` and
      the header `{env:MISHKA_MCP_KEY}`, or without both, then `opencode mcp auth`. A server named
      straight under `mcp` with `"enabled"` is OpenCode's older shape, which its schema marks
      deprecated; the current one has no `enabled` field (`"disabled": true` turns one off).
    * Cursor: `.cursor/mcp.json` with `${env:MISHKA_MCP_KEY}`, or the address alone; Cursor
      registers itself, so with "Agents may register themselves" off on the site its browser
      card says to turn it on or use a key.
    * Any client: Streamable HTTP, `POST` only, shown as a `curl` of `tools/list`; without a key
      the `401` names the sign-in.

  The real key is written only when the setup carries it (the drawer that shows a new key once);
  every other line names `MISHKA_MCP_KEY`.
  """

  use MishkaInstaller.Event.Hook, event: "hub:connect", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Connect

  @impl true
  def call(%{agents: agents} = data) when is_list(agents),
    do: {:reply, %{data | agents: agents ++ agents()}}

  def call(data), do: {:reply, data}

  @doc "Automation's own agents, as maps `MishkaAutomation.Hub.Connect` builds."
  @spec agents() :: [map()]
  def agents do
    [
      %{key: "claude_code", label: "Claude Code", order: 10, lines: &claude_code/1},
      %{key: "codex", label: "Codex", order: 20, lines: &codex/1},
      %{key: "opencode", label: "OpenCode", order: 30, lines: &opencode/1},
      %{key: "cursor", label: "Cursor", order: 40, lines: &cursor/1},
      %{key: "any", label: gettext_noop("Any client"), order: 90, lines: &any_client/1}
    ]
  end

  @doc "Claude Code's lines for one setup."
  @spec claude_code(Connect.setup()) :: [map()]
  def claude_code(%{way: :open} = setup) do
    [
      %{
        title: gettext("Claude Code: add it"),
        sub: gettext("In a terminal; no key, no sign-in"),
        text: "claude mcp add --transport http #{setup.name} #{setup.address}"
      },
      %{
        title: gettext("Or in the project's .mcp.json"),
        sub: gettext("--scope project writes the same"),
        text:
          Connect.json([
            {"mcpServers", [{setup.name, [{"type", "http"}, {"url", setup.address}]}]}
          ])
      }
    ]
  end

  def claude_code(%{way: :key} = setup) do
    header = Connect.bearer(setup.token, "$" <> Connect.key_variable())
    json_header = Connect.bearer(setup.token, "${" <> Connect.key_variable() <> "}")

    [
      %{
        title: gettext("Claude Code: add it"),
        sub: gettext("In a terminal"),
        text:
          "claude mcp add --transport http #{setup.name} #{setup.address} \\\n  --header \"Authorization: #{header}\""
      },
      %{
        title: gettext("Or in the project's .mcp.json"),
        sub: gettext("--scope project writes the same"),
        text:
          Connect.json([
            {"mcpServers",
             [
               {setup.name,
                [
                  {"type", "http"},
                  {"url", setup.address},
                  {"headers", [{"Authorization", json_header}]}
                ]}
             ]}
          ])
      }
    ]
  end

  def claude_code(setup) do
    [
      %{
        title: gettext("Claude Code: add it"),
        sub: gettext("A terminal, or .mcp.json in the project"),
        text: "claude mcp add --transport http #{setup.name} #{setup.address}"
      },
      %{
        title: gettext("Claude Code: then sign in"),
        sub:
          gettext("In a terminal, or run /mcp inside Claude Code; a browser opens on this site"),
        text: "claude mcp login #{setup.name}"
      },
      %{
        title: gettext("Good to know"),
        note: true,
        text:
          gettext(
            "A browser opens and the person signs in to this site. The agent then acts as that person. If a header is set that the hub refuses, Claude Code does not fall back to this sign-in: take the header out."
          )
      }
    ]
  end

  @doc "Codex's lines for one setup."
  @spec codex(Connect.setup()) :: [map()]
  def codex(%{way: :open} = setup) do
    [
      %{
        title: gettext("Codex: add it"),
        sub: "~/.codex/config.toml",
        text: "[mcp_servers.#{setup.name}]\nurl = #{JSON.encode!(setup.address)}"
      }
    ]
  end

  def codex(%{way: :key} = setup) do
    table = setup.name

    keep =
      case setup.token do
        nil ->
          []

        token ->
          [
            %{
              title: gettext("Keep the key"),
              sub: gettext("In the shell Codex starts from"),
              text: "export #{Connect.key_variable()}=#{token}"
            }
          ]
      end

    keep ++
      [
        %{
          title: gettext("Codex: add it"),
          sub: "~/.codex/config.toml",
          text:
            "[mcp_servers.#{table}]\nurl = #{JSON.encode!(setup.address)}\nbearer_token_env_var = #{JSON.encode!(Connect.key_variable())}"
        },
        %{
          title: gettext("Good to know"),
          note: true,
          text:
            gettext(
              "Codex reads the key from an environment variable; it has no place for the key itself."
            )
        }
      ]
  end

  def codex(setup) do
    table = setup.name

    [
      %{
        title: gettext("Codex: add it, then sign in"),
        sub: gettext("In a terminal; a browser opens on this site"),
        text: "codex mcp add #{table} --url #{setup.address}\ncodex mcp login #{table}"
      }
    ]
  end

  @doc "OpenCode's lines for one setup."
  @spec opencode(Connect.setup()) :: [map()]
  def opencode(%{way: :open} = setup) do
    [
      %{
        title: gettext("OpenCode: add it"),
        sub: "opencode.json",
        text: opencode_json(setup, [{"type", "remote"}, {"url", setup.address}, {"oauth", false}])
      }
    ]
  end

  def opencode(%{way: :key} = setup) do
    header = Connect.bearer(setup.token, "{env:" <> Connect.key_variable() <> "}")

    [
      %{
        title: gettext("OpenCode: add it"),
        sub: "opencode.json",
        text:
          opencode_json(setup, [
            {"type", "remote"},
            {"url", setup.address},
            {"oauth", false},
            {"headers", [{"Authorization", header}]}
          ])
      },
      %{
        title: gettext("Good to know"),
        note: true,
        text:
          gettext(
            "Start it with opencode --standalone: its background service doesn't know a key that was set after it started, and answers with 401."
          )
      }
    ]
  end

  def opencode(setup) do
    [
      %{
        title: gettext("OpenCode: add it"),
        sub: "opencode.json",
        text: opencode_json(setup, [{"type", "remote"}, {"url", setup.address}])
      },
      %{
        title: gettext("OpenCode: then sign in"),
        sub: gettext("A browser opens on this site"),
        text: "opencode mcp auth #{setup.name}"
      }
    ]
  end

  defp opencode_json(setup, server) do
    Connect.json([
      {"$schema", "https://opencode.ai/config.json"},
      {"mcp", [{"servers", [{setup.name, server}]}]}
    ])
  end

  @doc "Cursor's lines for one setup."
  @spec cursor(Connect.setup()) :: [map()]
  def cursor(%{way: :open} = setup) do
    [
      %{
        title: gettext("Cursor: add it"),
        sub: gettext("In .cursor/mcp.json of a project, or ~/.cursor/mcp.json for all"),
        text: Connect.json([{"mcpServers", [{setup.name, [{"url", setup.address}]}]}])
      }
    ]
  end

  def cursor(%{way: :key} = setup) do
    header = Connect.bearer(setup.token, "${env:" <> Connect.key_variable() <> "}")

    [
      %{
        title: gettext("Cursor: add it"),
        sub: gettext("In .cursor/mcp.json of a project, or ~/.cursor/mcp.json for all"),
        text:
          Connect.json([
            {"mcpServers",
             [{setup.name, [{"url", setup.address}, {"headers", [{"Authorization", header}]}]}]}
          ])
      }
    ]
  end

  def cursor(setup) do
    [
      %{
        title: gettext("Cursor: add it"),
        sub: gettext("In .cursor/mcp.json of a project, or ~/.cursor/mcp.json for all"),
        text: Connect.json([{"mcpServers", [{setup.name, [{"url", setup.address}]}]}])
      },
      %{
        title: gettext("Good to know"),
        note: true,
        text: cursor_note(setup.registration?)
      }
    ]
  end

  defp cursor_note(true),
    do:
      gettext(
        "Cursor registers itself with the site the first time, then a browser opens and the person signs in."
      )

  defp cursor_note(_off),
    do:
      gettext(
        "Cursor registers itself with the site before it signs in, and this site does not let agents register themselves. Turn on \"Agents may register themselves\" in the hub's settings, or use a key."
      )

  @doc "The lines of any MCP client for one setup: Streamable HTTP, POST only."
  @spec any_client(Connect.setup()) :: [map()]
  def any_client(%{way: :open} = setup) do
    [
      %{
        title: gettext("Any MCP client"),
        sub: gettext("Streamable HTTP, POST only, one message a request"),
        text: curl(setup.address, [])
      },
      %{
        title: gettext("Good to know"),
        note: true,
        text:
          gettext(
            "No key and no sign-in: a key sent here is not read. Each address has its calls a minute; past them the answer is 429 with Retry-After."
          )
      }
    ]
  end

  def any_client(%{way: :key} = setup) do
    header = Connect.bearer(setup.token, "$" <> Connect.key_variable())

    [
      %{
        title: gettext("Any MCP client"),
        sub: gettext("Streamable HTTP, POST only: GET answers 405"),
        text: curl(setup.address, ["-H \"Authorization: #{header}\""])
      }
    ]
  end

  def any_client(setup) do
    [
      %{
        title: gettext("Any MCP client"),
        sub: gettext("Streamable HTTP, POST only: GET answers 405"),
        text: curl(setup.address, [])
      },
      %{
        title: gettext("Good to know"),
        note: true,
        text:
          gettext(
            "Without a key the answer is 401 with a WWW-Authenticate header that names this site's sign-in. An agent that speaks MCP's OAuth follows it and opens a browser."
          )
      }
    ]
  end

  defp curl(address, headers) do
    lines =
      ["curl #{address}"] ++
        headers ++
        [
          "-H \"Content-Type: application/json\"",
          "-H \"Accept: application/json, text/event-stream\"",
          "-d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/list\"}'"
        ]

    Enum.join(lines, " \\\n  ")
  end
end
