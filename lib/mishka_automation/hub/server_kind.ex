# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ServerKind do
  @moduledoc """
  A kind of outside server behind the MCP hub (#183), a plugin on `"hub:server_kinds"`
  (`MishkaAutomation.Events.hub_server_kinds/0`): how the hub reads a server's tools, calls one and
  asks whether it answers. Automation's own are `mcp` (`MishkaAutomation.Hub.Servers.Mcp`, an MCP
  server over Streamable HTTP; `bridge`, a local program behind one, is the same module) and
  `openapi` (`MishkaAutomation.Hub.Servers.OpenApi`, a service with an OpenAPI description); an
  extension adds another, such as a GraphQL API, with a module of this behaviour:

      defmodule MyExtension.Hub.Kinds do
        use MishkaInstaller.Event.Hook, event: "hub:server_kinds", initial: %{priority: 50}

        @impl true
        def call(%{kinds: kinds} = data),
          do: {:reply, %{data | kinds: kinds ++ [%{key: "graphql", label: "A GraphQL API", module: MyExtension.GraphqlKind}]}}
      end

  The event's data is `%{kinds: [...], auths: [...]}`; `auths` are the ways to sign in
  (`MishkaAutomation.Hub.ServerAuth`). A map that does not build is dropped with one warning.

  Each callback is handed the `MishkaAutomation.HubServer` row and `auth`, what its sign-in gives
  (`{module, opts}` of `AshAi.Mcp.Client.Auth`, or nil), and answers plain data:

    * `tools/2`: the tool definitions, `{:ok, [%{"name", "description", "inputSchema",
      "annotations"}], %{protocol_version: …}}`;
    * `call/4`: one tool by the server's own name, with its arguments:
      `{:ok, %{content: [...], structured_content: term, is_error: boolean}}`;
    * `check/2`: whether it answers, `:ok`;
    * `limits/0` (optional): what the kind itself never takes past, `%{max_bytes:, max_tools:}`
      (the largest answer, the most tools it reads), each nil when it sets none; a server's page
      shows them under Safety.

  Each answers `{:error, reason}` when it fails; `MishkaAutomation.Hub.Servers.sentence/1` says the
  reason in words, and a kind's own reason may be a sentence already. `{:not_sent, sentence}` is a
  call the kind did not send, such as one with a wrong argument: it counts as no failure of the
  server.
  """

  use GuardedStruct

  @type auth :: {module(), keyword()} | nil

  @callback tools(server :: struct(), auth()) :: {:ok, [map()], map()} | {:error, term()}
  @callback call(server :: struct(), auth(), name :: String.t(), arguments :: map()) ::
              {:ok, map()} | {:error, term()}
  @callback check(server :: struct(), auth()) :: :ok | {:error, term()}
  @callback limits() :: %{max_bytes: pos_integer() | nil, max_tools: pos_integer() | nil}
  @optional_callbacks limits: 0

  guardedstruct authorized_fields: true do
    field :key, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z0-9_]+$)"

    field :label, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, max_len=80)"

    field :summary, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=300])"
    field :module, atom(), enforce: true, derives: "validate(atom)"
  end
end
