# SPDX-FileCopyrightText: 2026 Mishka Group contributors <https://github.com/mishka-group/mishka_automation/graphs/contributors>
#
# SPDX-License-Identifier: Apache-2.0

defmodule MishkaAutomation.Hub.ServerAuth do
  @moduledoc """
  A way the hub signs in at an outside server (#183), on `"hub:server_kinds"` beside the kinds
  (`MishkaAutomation.Hub.ServerKind`), in the event's `auths`. Automation's own are `none`, `key`
  (one shared key, `MishkaAutomation.Hub.Servers.KeySignIn`) and `oauth` (each person's own
  account, `MishkaAutomation.Hub.Servers.OAuthSignIn`); an extension adds another the same way:

      def call(%{auths: auths} = data),
        do: {:reply, %{data | auths: auths ++ [%{key: "signed", label: "Signed requests", module: MyExtension.SignedRequests}]}}

  The module answers:

    * `auth/2`: for a call of the server row as the user (nil for the system's checks), what
      `AshAi.Mcp.Client` signs in with, `{module, opts}` of `AshAi.Mcp.Client.Auth`, or nil for no
      sign-in. The hub's own key and a caller's own token are never in it: what a server gets is
      what its sign-in says.
    * `per_person?/0`: whether each person signs in on their own; then a person without a sign-in
      (`MishkaAutomation.HubSignIn`) sees none of the server's tools.
  """

  use GuardedStruct

  @callback auth(server :: struct(), user :: struct() | nil) :: {module(), keyword()} | nil
  @callback per_person?() :: boolean()

  guardedstruct authorized_fields: true do
    field :key, String.t(),
      enforce: true,
      derives: "sanitize(trim, downcase) validate(string, max_len=40, regex=^[a-z0-9_]+$)"

    field :label, String.t(),
      enforce: true,
      derives: "sanitize(trim) validate(string, max_len=80)"

    field :summary, String.t(), derives: "sanitize(trim) validate(optional=[string, max_len=300])"
    field :module, atom(), derives: "validate(optional=[atom])"
  end
end
