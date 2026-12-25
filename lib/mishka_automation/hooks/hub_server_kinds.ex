# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hooks.HubServerKinds do
  @moduledoc """
  Automation's own kinds of outside server and ways to sign in there, on `"hub:server_kinds"` like
  any extension's (`MishkaAutomation.Hub.ServerKind`, `MishkaAutomation.Hub.ServerAuth`):

    * the kinds `mcp`, an MCP server over Streamable HTTP (`MishkaAutomation.Hub.Servers.Mcp`),
      `openapi`, a service with an OpenAPI description, whose operations are tools
      (`MishkaAutomation.Hub.Servers.OpenApi`), and `bridge`, a local program that speaks MCP over its own input and output, reached the same way
      through a bridge that gives it an https address (`docs/mcp-hub.md`, "A local program behind a
      bridge");
    * the sign-ins `oauth` (each person signs in with their own account,
      `MishkaAutomation.Hub.Servers.OAuthSignIn`), `key` (one shared key, sealed,
      `MishkaAutomation.Hub.Servers.KeySignIn`) and `none` (for a public server that only gives
      public data).

  Their labels are translated where they are drawn.
  """

  use MishkaInstaller.Event.Hook, event: "hub:server_kinds", initial: %{priority: 10}
  use Gettext, backend: MishkaCmsCore.Gettext

  alias MishkaAutomation.Hub.Servers.{KeySignIn, Mcp, OAuthSignIn, OpenApi}

  @impl true
  def call(%{kinds: kinds, auths: auths} = data) when is_list(kinds) and is_list(auths),
    do: {:reply, %{data | kinds: kinds ++ kinds(), auths: auths ++ auths()}}

  def call(data), do: {:reply, data}

  @doc "The kinds this plugin adds."
  @spec kinds() :: [map()]
  def kinds,
    do: [
      %{
        key: "mcp",
        label: gettext_noop("An MCP server"),
        summary: gettext_noop("A server on the internet that speaks MCP."),
        module: Mcp
      },
      %{
        key: "openapi",
        label: gettext_noop("An API as tools"),
        summary: gettext_noop("An OpenAPI file. Each operation you pick becomes a tool."),
        module: OpenApi
      },
      %{
        key: "bridge",
        label: gettext_noop("A local program behind a bridge"),
        summary:
          gettext_noop(
            "A program on one of your machines. Start a bridge in front of it that speaks MCP over https, then give the bridge's address."
          ),
        module: Mcp
      }
    ]

  @doc "The ways to sign in this plugin adds."
  @spec auths() :: [map()]
  def auths,
    do: [
      %{
        key: "oauth",
        label: gettext_noop("Each person signs in"),
        summary:
          gettext_noop("A call runs as the person who makes it, with their own account there."),
        module: OAuthSignIn
      },
      %{
        key: "key",
        label: gettext_noop("One shared key"),
        summary: gettext_noop("Every call uses the same key, sealed on this site."),
        module: KeySignIn
      },
      %{
        key: "none",
        label: gettext_noop("No sign-in"),
        summary: gettext_noop("For a public server that gives only public data.")
      }
    ]
end
